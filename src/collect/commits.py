"""뉴스 봇 저장소의 최근 커밋을 GitHub API로 읽습니다. 커밋 메시지와 바뀐 파일 이름만 씁니다."""
from __future__ import annotations

import os
import re
import urllib.parse
from datetime import datetime, timedelta

from ..http import request_json


def api_base() -> str:
    return os.environ.get("GITHUB_API_URL", "https://api.github.com").rstrip("/")


def headers(token: str | None) -> dict:
    h = {"Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"}
    if token:
        h["Authorization"] = f"Bearer {token}"
    return h


def collect_commits(cfg: dict, now: datetime, used: set[str], token: str | None) -> list[dict]:
    repo = (cfg.get("repo") or "").strip()
    if not repo:
        return []
    if not re.fullmatch(r"[\w.\-]+/[\w.\-]+", repo):
        raise ValueError('config.yml의 source.repo는 "계정/저장소" 형식이어야 합니다.')

    query = {"since": (now - timedelta(days=cfg["lookback_days"])).isoformat(), "per_page": 100}
    if cfg.get("branch"):
        query["sha"] = cfg["branch"]
    listing = request_json("커밋 목록 읽기",
                           f"{api_base()}/repos/{repo}/commits?{urllib.parse.urlencode(query)}",
                           headers=headers(token))
    ignore = [re.compile(p) for p in cfg.get("ignore_messages") or []]
    items = []
    for c in listing:
        message = c["commit"]["message"].strip()
        source_id = f"commit:{c['sha'][:12]}"
        if source_id in used or any(rx.search(message) for rx in ignore):
            continue
        detail = request_json("커밋 읽기", f"{api_base()}/repos/{repo}/commits/{c['sha']}", headers=headers(token))
        files = [f"{f['status']}: {f['filename']}" for f in detail.get("files", [])]
        limit = cfg["max_files_per_commit"]
        if len(files) > limit:
            files = files[:limit] + [f"그 밖에 {len(files) - limit}개"]
        items.append({
            "id": source_id, "type": "commit", "date": c["commit"]["author"]["date"],
            "label": message.splitlines()[0], "text": message, "files": files, "url": c["html_url"],
        })
        if len(items) >= cfg["max_commits"]:
            break
    return items
