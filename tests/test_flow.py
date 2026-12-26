"""샘플 소재로 수집부터 붙여넣기 묶음과 알림까지."""
import json
import re
import shutil
import zipfile
from pathlib import Path

import pytest

from src.cli import main
from src.collect.history import MARKER

from .fake_services import SAMPLES, sample


def outputs(tmp_path) -> dict:
    text = (tmp_path / "output").read_text("utf-8")
    return {k: v for k, _, v in re.findall(r"^(\w+)<<(\w+)\n(.*?)\n\2$", text, re.M | re.S)}


def draft(repo, tmp_path, *extra) -> int:
    return main(["--root", str(repo), "draft", "--work", str(tmp_path / "work"), *extra])


@pytest.fixture
def memo(repo):
    shutil.copy(SAMPLES / "memo.md", repo / "memos/news-bot-dedupe.md")


def test_whole_flow(repo, memo, fake, tmp_path):
    fake.answers = [sample("outline.json"), sample("draft_bad.json"), sample("draft_good.json")]
    assert draft(repo, tmp_path) == 0
    out = outputs(tmp_path)
    assert out["status"] == "created" and out["branch"] == f"draft/{out['post']}"

    # Claude 요청: 개요는 Haiku, 본문은 Sonnet, 둘 다 스키마를 강제
    outline, first, second = fake.claude
    assert outline["model"] == "claude-haiku-5-5" and "fallbacks" not in outline
    assert first["model"] == second["model"] == "claude-sonnet-5-5"
    assert first["fallbacks"] == "default" and "server-side-fallback-2026-07-01" in first["_beta"]
    assert all(r["output_config"]["format"]["type"] == "json_schema" and r["stream"] for r in fake.claude)
    assert "Merge branch" not in outline["messages"][0]["content"]
    assert "소재에 없는 링크입니다: https://unknown.example.org/post" in second["messages"][0]["content"]

    post = repo / "posts" / out["post"]
    meta = json.loads((post / "meta.json").read_text("utf-8"))
    assert meta["status"] == "draft" and len(meta["sources"]) == 3 and meta["schedule_at"][11:] == "09:00:00+09:00"
    assert (post / "post.md").read_text("utf-8").startswith("# 뉴스 요약 봇의 중복 저장")
    body = (tmp_path / "work/pr_body.md").read_text("utf-8")
    assert "모두 통과했습니다" in body and json.loads(MARKER.search(body).group(1)) == [s["id"] for s in meta["sources"]]

    # 승인하면서 제목을 고친 경우
    text = (post / "post.md").read_text("utf-8").replace("# 뉴스 요약 봇의 중복 저장", "# 고친 제목 </script>{{BODY}}", 1)
    (post / "post.md").write_text(text, "utf-8")
    dist = tmp_path / "dist"
    assert main(["--root", str(repo), "package", out["post"], "--dist", str(dist)]) == 0
    page = (dist / out["post"] / "paste.html").read_text("utf-8")
    assert "고친 제목 &lt;/script&gt;{{BODY}}" in page and page.count("</script>") == 1
    data = json.loads(re.search(r"^const post = (.*);$", page, re.M).group(1))
    assert data["title"].startswith("고친 제목") and data["tags"].startswith("#Firestore")
    assert "\u00a0\u00a0\u00a0\u00a0digest = " in data["html"]
    with zipfile.ZipFile(dist / f"{out['post']}.zip") as z:
        assert set(z.namelist()) == {f"{out['post']}/paste.html", f"{out['post']}/post.md"}

    # 맥 앱용 자료는 붙여넣기 페이지와 같은 내용
    app = json.loads((post / "paste" / "post.json").read_text("utf-8"))
    assert (app["title"], app["html"], app["text"]) == (data["title"], data["html"], data["text"])
    assert " ".join(f"#{t}" for t in app["tags"]) == data["tags"]
    assert app["schedule_at"].endswith("+09:00") and app["images"] == [] and app["warnings"] == []

    assert main(["--root", str(repo), "approve", out["post"]]) == 0
    assert json.loads((post / "meta.json").read_text("utf-8"))["status"] == "approved"
    assert main(["notify", "준비됐어요", "--url", "https://example.com"]) == 0
    assert fake.telegram[0]["chat_id"] == "42" and fake.telegram[0]["text"] == "준비됐어요\nhttps://example.com"

    # 다음 날: 쓴 소재는 빠져서 건너뜀
    shutil.rmtree(tmp_path / "work")
    fake.claude.clear()
    assert draft(repo, tmp_path) == 0
    assert outputs(tmp_path)["status"] == "skipped" and not fake.claude


def test_resume_after_failure(repo, memo, fake, tmp_path, capsys):
    fake.answers = [sample("outline.json"), ("stop", "schema_enforcement_failed"), ("stop", "max_tokens")]
    assert draft(repo, tmp_path) == 1
    assert "max_tokens" in capsys.readouterr().err
    fake.answers, fake.claude, fake.github = [sample("draft_good.json")], [], []
    assert draft(repo, tmp_path) == 0
    assert [r["model"] for r in fake.claude] == ["claude-sonnet-5-5"] and not fake.github


def test_refusal_and_api_errors_are_reported(repo, memo, fake, tmp_path, capsys):
    fake.answers = [("stop", "refusal")]
    assert draft(repo, tmp_path) == 1
    assert "거절" in capsys.readouterr().err
    fake.fail = {"/v1/messages": 401}
    assert draft(repo, tmp_path) == 1
    assert "ANTHROPIC_API_KEY" in capsys.readouterr().err


def test_waiting_draft_blocks_new_one(repo, memo, fake, tmp_path):
    fake.pulls = [{"state": "open", "html_url": "https://github.com/x/1", "title": "초안", "body": "", "merged_at": None,
                   "head": {"ref": "draft/2026-12-23-a"}}]
    assert draft(repo, tmp_path) == 0
    assert outputs(tmp_path)["status"] == "skipped" and not fake.claude


def test_rejected_sources_are_not_offered_again(repo, memo, fake, tmp_path):
    ids = sample("outline.json")["source_ids"]
    fake.pulls = [{"state": "closed", "html_url": "u", "title": "t", "merged_at": None, "head": {"ref": "draft/a"},
                   "body": f"<!-- blog-autopost-sources: {json.dumps(ids)} -->"}]
    assert draft(repo, tmp_path) == 0
    assert outputs(tmp_path)["status"] == "skipped"
    fake.answers = [sample("outline.json"), sample("draft_good.json")]
    assert draft(repo, tmp_path, "--reuse-rejected") == 0
    assert outputs(tmp_path)["status"] == "created"


def test_secrets_never_leave(repo, fake, tmp_path):
    key = "sk-ant-api03-" + "a1B2" * 8
    (repo / "memos/leak.md").write_text(f"키를 {key} 로 바꿨다. " + "내용을 채우는 문장입니다. " * 10, "utf-8")
    leaky = sample("draft_good.json")
    leaky["body_markdown"] += f"\n\n키는 {key} 입니다."
    fake.answers = [{**sample("outline.json"), "source_ids": ["memo:memos/leak.md"]}, leaky, leaky]
    assert draft(repo, tmp_path) == 0
    assert key not in json.dumps(fake.claude[:2], ensure_ascii=False)
    saved = next((repo / "posts").glob("*/post.md")).read_text("utf-8")
    assert key not in saved and "[가림: Claude API 키]" in saved
    assert "저장하기 전에 가렸습니다" in (tmp_path / "work/pr_body.md").read_text("utf-8")


def test_outline_skip(repo, memo, fake, tmp_path):
    fake.answers = [{"decision": "skip", "reason": "사소한 수정뿐", "topic": "", "reader": "", "source_ids": [], "titles": [], "sections": []}]
    assert draft(repo, tmp_path) == 0
    assert "사소한 수정뿐" in outputs(tmp_path)["reason"] and not list((repo / "posts").iterdir())


def test_telegram_error_hides_token(fake, capsys):
    fake.fail = {"/sendMessage": 400}
    assert main(["notify", "x"]) == 1
    assert "bot-token" not in capsys.readouterr().err


def test_package_rejects_paths(repo, capsys):
    assert main(["--root", str(repo), "package", "../../etc"]) == 1
    assert main(["--root", str(repo), "package", "posts/.."]) == 1
