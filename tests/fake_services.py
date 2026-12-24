"""시험용 가짜 GitHub, Claude, 텔레그램 서버. 실제 SDK와 요청 코드가 그대로 이 서버로 요청을 보냅니다."""
from __future__ import annotations

import json
import re
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SAMPLES = Path(__file__).resolve().parent.parent / "samples"
SOURCE_REPO = "someone/news-summary-bot"


def sample(name: str):
    return json.loads((SAMPLES / name).read_text("utf-8"))


class FakeServices:
    def __init__(self):
        self.answers: list = []          # Claude가 차례로 줄 답. dict면 JSON, ("stop", 이유)면 그 이유로 멈춤
        self.claude: list[dict] = []     # 받은 요청 본문
        self.telegram: list[dict] = []
        self.github: list[str] = []
        self.pulls: list[dict] = []
        self.fail: dict[str, int] = {}   # 경로 일부 → 돌려줄 HTTP 오류
        handler = type("Handler", (_Handler,), {"fake": self})
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.url = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def env(self) -> dict:
        return {"GITHUB_API_URL": self.url, "ANTHROPIC_BASE_URL": self.url, "TELEGRAM_API_URL": self.url,
                "ANTHROPIC_API_KEY": "test-key", "SOURCE_REPO_TOKEN": "source-token", "GITHUB_TOKEN": "repo-token",
                "GITHUB_REPOSITORY": "someone/blog-autopost", "TELEGRAM_BOT_TOKEN": "bot-token", "TELEGRAM_CHAT_ID": "42",
                "NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}


class _Handler(BaseHTTPRequestHandler):
    fake: FakeServices

    def log_message(self, *args):
        pass

    def reply(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def failed(self):
        for part, status in self.fake.fail.items():
            if part in self.path:
                self.reply(status, {"message": "가짜 오류", "type": "error", "error": {"type": "api_error", "message": "가짜 오류"}})
                return True
        return False

    def do_GET(self):
        self.fake.github.append(self.path)
        if self.failed():
            return
        if self.path.startswith("/repos/someone/blog-autopost/pulls?"):
            assert self.headers["Authorization"] == "Bearer repo-token"
            return self.reply(200, self.fake.pulls)
        assert self.headers["Authorization"] == "Bearer source-token"
        commits = [{"sha": c["sha"], "html_url": f"https://github.com/{SOURCE_REPO}/commit/{c['sha']}",
                    "commit": {"message": c["message"], "author": {"date": c["date"]}},
                    "files": [{"status": s, "filename": f} for s, f in c["files"]]} for c in sample("commits.json")]
        if self.path.startswith(f"/repos/{SOURCE_REPO}/commits?"):
            assert "since=" in self.path
            return self.reply(200, [{k: v for k, v in c.items() if k != "files"} for c in commits])
        found = re.fullmatch(rf"/repos/{SOURCE_REPO}/commits/(\w+)", self.path)
        self.reply(200, next(c for c in commits if c["sha"] == found.group(1)))

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.failed():
            return
        if self.path == "/botbot-token/sendMessage":
            self.fake.telegram.append(body)
            return self.reply(200, {"ok": True, "result": {}})
        assert self.path.split("?")[0] == "/v1/messages", self.path
        body["_beta"] = self.headers.get("anthropic-beta", "")
        self.fake.claude.append(body)
        answer = self.fake.answers.pop(0)
        stop, text = ("end_turn", json.dumps(answer, ensure_ascii=False)) if isinstance(answer, dict) else (answer[1], "")
        self.reply(200, sse(body["model"], text, stop), "text/event-stream")


def sse(model: str, text: str, stop: str) -> bytes:
    """Messages API의 스트리밍 응답 모양. 생각 조각이 글 앞에 하나 옵니다."""
    details = {"type": "refusal", "category": "general_harms", "explanation": None} if stop == "refusal" else None
    events = [
        {"type": "message_start", "message": {"id": "msg_test", "type": "message", "role": "assistant", "model": model,
                                              "content": [], "stop_reason": None, "stop_sequence": None,
                                              "usage": {"input_tokens": 3000, "output_tokens": 1}}},
        {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": "", "signature": ""}},
        {"type": "content_block_delta", "index": 0, "delta": {"type": "signature_delta", "signature": "sig"}},
        {"type": "content_block_stop", "index": 0},
    ]
    if text:
        events.append({"type": "content_block_start", "index": 1, "content_block": {"type": "text", "text": ""}})
        events += [{"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": text[i:i + 200]}}
                   for i in range(0, len(text), 200)]
        events.append({"type": "content_block_stop", "index": 1})
    events += [{"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None, "stop_details": details},
                "usage": {"output_tokens": 2000}}, {"type": "message_stop"}]
    return "".join(f"event: {e['type']}\ndata: {json.dumps(e, ensure_ascii=False)}\n\n" for e in events).encode()
