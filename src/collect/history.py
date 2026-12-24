"""이미 쓴 소재와 지난 글을 찾습니다. posts/의 meta.json과 초안 PR 본문의 표시를 함께 봅니다."""
from __future__ import annotations

import json
import re
from pathlib import Path

from ..http import request_json
from .commits import api_base, headers

MARKER = re.compile(r"<!-- blog-autopost-sources: (\[.*?\]) -->")
BRANCH_PREFIX = "draft/"


def marker(source_ids: list[str]) -> str:
    # '-->'가 끼어들어 주석이 일찍 닫히지 않게 '>'를 이스케이프합니다.
    return f"<!-- blog-autopost-sources: {json.dumps(source_ids).replace('>', chr(92) + 'u003e')} -->"


def past_posts(root: Path) -> list[dict]:
    posts = []
    for path in sorted((root / "posts").glob("*/meta.json")):
        posts.append({**json.loads(path.read_text("utf-8")), "dir": path.parent.name})
    return posts


def draft_pulls(repo: str | None, token: str | None) -> list[dict]:
    """이 저장소의 최근 초안 PR. 로컬 실행처럼 저장소 정보가 없으면 빈 목록."""
    if not (repo and token):
        return []
    pulls = request_json("초안 PR 목록 읽기",
                         f"{api_base()}/repos/{repo}/pulls?state=all&sort=created&direction=desc&per_page=100",
                         headers=headers(token))
    result = []
    for p in pulls:
        if not p["head"]["ref"].startswith(BRANCH_PREFIX):
            continue
        found = MARKER.search(p.get("body") or "")
        result.append({"open": p["state"] == "open", "url": p["html_url"], "title": p["title"],
                       "merged": bool(p.get("merged_at")), "sources": json.loads(found.group(1)) if found else []})
    return result


def used_sources(posts: list[dict], pulls: list[dict], reuse_rejected: bool) -> set[str]:
    used = {s["id"] for p in posts for s in p.get("sources", [])}
    for p in pulls:
        if p["open"] or p["merged"] or not reuse_rejected:
            used.update(p["sources"])
    return used
