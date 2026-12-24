"""명령줄 입구.

  python -m src.cli draft                    소재 수집 → 개요 → 본문 → 검사 → posts/에 저장
  python -m src.cli package posts/<글>       승인된 글을 붙여넣기 묶음으로 만들기
  python -m src.cli approve posts/<글>       상태를 approved로 바꾸기
  python -m src.cli notify "문장" --url 주소   텔레그램 알림
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import uuid
from datetime import datetime
from pathlib import Path

from .check import secrets
from .check.lint import lint
from .collect.commits import collect_commits
from .collect.history import draft_pulls, marker, past_posts, used_sources
from .collect.memos import collect_memos
from .config import KST, ROOT, load_config, load_rules
from .notify import telegram
from .package.paste_page import build_package
from .post import load_post, next_slot, post_dir, save_post, taken_dates, write_meta


class Skip(Exception):
    """오늘은 글을 만들지 않는다는 정상 종료."""


def output(**values: str) -> None:
    """GitHub Actions의 다음 단계로 값을 넘깁니다."""
    path = os.environ.get("GITHUB_OUTPUT")
    for key, value in values.items():
        print(f"{key}: {value}")
        if path:
            end = uuid.uuid4().hex
            with open(path, "a", encoding="utf-8") as f:
                f.write(f"{key}<<{end}\n{value}\n{end}\n")


class Steps:
    """단계마다 결과 파일을 남기고, 다시 실행하면 이미 있는 단계는 건너뜁니다."""

    def __init__(self, work: Path):
        self.work = work
        work.mkdir(parents=True, exist_ok=True)

    def run(self, name: str, make):
        path = self.work / f"{name}.json"
        if path.exists():
            print(f"[{name}] 이전 결과를 씁니다.")
            return json.loads(path.read_text("utf-8"))
        print(f"[{name}] 실행")
        result = make()
        temp = path.with_suffix(".tmp")
        temp.write_text(json.dumps(result, ensure_ascii=False, indent=1), "utf-8")
        temp.replace(path)
        return result


def collect(root: Path, cfg: dict, now: datetime, reuse_rejected: bool) -> dict:
    token = os.environ.get("GITHUB_TOKEN")
    past, pulls = past_posts(root), draft_pulls(os.environ.get("GITHUB_REPOSITORY"), token)
    waiting = [p for p in pulls if p["open"]]
    if waiting:
        raise Skip(f"승인을 기다리는 초안이 있어 새로 만들지 않았습니다: {waiting[0]['url']}")
    used = used_sources(past, pulls, reuse_rejected)
    commits = collect_commits(cfg["source"], now, used, os.environ.get("SOURCE_REPO_TOKEN") or token)
    items = collect_memos(root, used) + commits
    for item in items:
        item["text"], item["label"] = secrets.redact(item["text"]), secrets.redact(item["label"])
    size = sum(len(i["text"]) for i in items)
    print(f"소재 {len(items)}개, {size:,}자")
    if size < cfg["source"]["min_chars"]:
        raise Skip(f"새 소재가 모자랍니다 ({size}자). memos/에 메모를 추가하면 다음 실행 때 씁니다.")
    return {"now": now.isoformat(), "items": items}


def cmd_draft(args) -> None:
    import anthropic  # 다른 명령은 이 패키지 없이도 돌아갑니다
    from .write.draft import write_draft
    from .write.outline import make_outline

    root, cfg = args.root, load_config(args.root)
    steps, models = Steps(args.work), cfg["models"]
    material = steps.run("1-material", lambda: collect(root, cfg, datetime.now(KST), args.reuse_rejected))
    now, items, past = datetime.fromisoformat(material["now"]), material["items"], past_posts(root)
    if not (os.environ.get("ANTHROPIC_API_KEY") or os.environ.get("ANTHROPIC_AUTH_TOKEN")):
        raise RuntimeError("ANTHROPIC_API_KEY가 없습니다. 저장소 Settings의 Secrets에 등록해 주세요.")
    client = anthropic.Anthropic()

    def outline_step():
        data, usage = make_outline(client, root, models["outline"], items, [p["title"] for p in past[-30:]])
        return {"data": data, "usage": usage}
    outline = steps.run("2-outline", outline_step)
    if outline["data"]["decision"] == "skip":
        raise Skip(f"글이 될 만한 소재가 없습니다: {outline['data']['reason']}")

    chosen = [i for i in items if i["id"] in outline["data"]["source_ids"]]
    length = (cfg["lint"]["min_chars"], cfg["lint"]["max_chars"])

    def draft_step(previous=None, problems=None):
        data, usage = write_draft(client, root, models["draft"], outline["data"], items, length, previous, problems)
        return {"data": data, "usage": usage, "issues": lint(data, cfg["lint"], sources=chosen, past=past, now=now)}
    drafts = [steps.run("3-draft", draft_step)]
    problems = [i["message"] for i in drafts[0]["issues"] if i["retry"]]
    if problems:
        print("검사에 걸려 한 번 다시 씁니다:", *problems, sep="\n- ")
        drafts.append(steps.run("4-rewrite", lambda: draft_step(drafts[0]["data"], problems)))
    # 문제가 더 적은 글을 고르고, 같으면 다시 쓴 글을 고릅니다.
    best = min(reversed(drafts), key=lambda d: sum(i["retry"] for i in d["issues"]))

    draft, issues = best["data"], best["issues"]
    if any(i["code"] == "secret" for i in issues):
        draft = {k: secrets.redact(v) if isinstance(v, str) else [secrets.redact(x) for x in v] for k, v in draft.items()}
        issues = [{**i, "message": i["message"] + " 저장하기 전에 가렸습니다."} if i["code"] == "secret" else i for i in issues]

    usage = [outline["usage"], *(d["usage"] for d in drafts)]
    meta = {
        "created_at": now.isoformat(timespec="seconds"),
        "schedule_at": next_slot(now, cfg["blog"]["publish_time"], taken_dates(past)).isoformat(),
        "sources": [{k: i[k] for k in ("id", "type", "label", "url")} for i in chosen],
        "status": "draft", "posted_url": "",
    }
    path = save_post(root, draft, meta, cfg["blog"].get("disclosure") or "")
    body = pr_body(draft, meta, outline["data"], issues, usage)
    (args.work / "pr_body.md").write_text(body, "utf-8")
    output(status="created", post=path.name, branch=f"draft/{path.name}", title=draft["title"])


def pr_body(draft: dict, meta: dict, outline: dict, issues: list[dict], usage: list[dict]) -> str:
    def line(text):      # 소재의 글자가 PR 서식이나 멘션으로 해석되지 않게 합니다
        return " ".join(text.split()).replace("[", "(").replace("]", ")").replace("@", "@\u200b").replace("<", "&lt;")
    checks = [f"- ⚠️ {line(i['message'])}" for i in issues] or ["- 모두 통과했습니다."]
    sources = [f"- [{line(s['label'])}]({s['url']})" for s in meta["sources"]]
    other = [f"- {line(t)}" for t in outline["titles"] if t != draft["title"]]
    cost = sum(u["cost_usd"] for u in usage)
    tokens = sum(u["input_tokens"] for u in usage), sum(u["output_tokens"] for u in usage)
    return "\n".join([
        f"{line(draft['summary'])}", "",
        "**승인하려면** `post.md`를 읽고 고친 뒤 머지하세요. 머지하면 붙여넣기 묶음이 만들어집니다. "
        "쓰지 않을 글이면 PR을 닫으세요. 이 소재는 다시 나오지 않습니다.", "",
        "### 검사 결과", *checks, "", "### 소재", *sources, "", "### 다른 제목 후보", *(other or ["- 없음"]), "",
        f"추천 예약 시각 {meta['schedule_at'][:16].replace('T', ' ')} · 입력 {tokens[0]:,} / 출력 {tokens[1]:,} 토큰 · 약 ${cost:.3f}",
        "", marker([s["id"] for s in meta["sources"]]), "",
    ])


def cmd_package(args) -> None:
    cfg, past = load_config(args.root), past_posts(args.root)
    path = post_dir(args.root, args.post.rstrip("/").split("/")[-1])
    post, now = load_post(path), datetime.now(KST)
    if datetime.fromisoformat(post["schedule_at"]) < now:
        post["schedule_at"] = next_slot(now, cfg["blog"]["publish_time"], taken_dates(past, path.name)).isoformat()
        # 다음 글이 같은 날을 고르지 않게 바뀐 시각을 남깁니다.
        write_meta(path, {**json.loads((path / "meta.json").read_text("utf-8")), "schedule_at": post["schedule_at"]})
    files = {f.relative_to(path).as_posix() for f in path.rglob("*") if f.is_file()}
    # 승인하며 직접 넣은 링크는 사람이 확인한 것이므로 링크 검사는 하지 않습니다.
    issues = [i for i in lint(post, cfg["lint"], sources=[], past=[p for p in past if p["dir"] != path.name],
                              now=now, image_files=files) if i["code"] != "link"]
    folder, archive = build_package(path, post, issues, cfg, load_rules(args.root), args.dist)
    output(folder=str(folder), archive=str(archive), title=post["title"],
           schedule=post["schedule_at"][:16].replace("T", " "), warnings=str(len(issues)))


def cmd_approve(args) -> None:
    path = post_dir(args.root, args.post.rstrip("/").split("/")[-1])
    post = load_post(path)
    if post["status"] == "draft":
        meta = json.loads((path / "meta.json").read_text("utf-8"))
        write_meta(path, {**meta, "title": post["title"], "images": post["images"], "status": "approved"})
    output(status="approved")


def cmd_notify(args) -> None:
    telegram.send("\n".join(filter(None, [args.text, args.url])))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m src.cli")
    parser.add_argument("--root", type=Path, default=ROOT, help=argparse.SUPPRESS)
    sub = parser.add_subparsers(required=True)
    p = sub.add_parser("draft")
    p.add_argument("--work", type=Path, default=ROOT / "work")
    p.add_argument("--reuse-rejected", action="store_true", help="닫은 PR의 소재도 다시 후보에 넣기")
    p.set_defaults(func=cmd_draft)
    p = sub.add_parser("package")
    p.add_argument("post")
    p.add_argument("--dist", type=Path, default=ROOT / "dist")
    p.set_defaults(func=cmd_package)
    p = sub.add_parser("approve")
    p.add_argument("post")
    p.set_defaults(func=cmd_approve)
    p = sub.add_parser("notify")
    p.add_argument("text")
    p.add_argument("--url", default="")
    p.set_defaults(func=cmd_notify)
    args = parser.parse_args(argv)
    try:
        args.func(args)
    except Skip as e:
        output(status="skipped", reason=str(e))
    except (RuntimeError, ValueError, FileNotFoundError) as e:
        print(f"오류: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
