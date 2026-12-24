"""posts/날짜-슬러그/ 폴더의 글 읽기와 쓰기, 추천 예약 시각."""
from __future__ import annotations

import json
import re
from datetime import datetime, time, timedelta
from pathlib import Path

from . import md
from .config import KST


def next_slot(now: datetime, publish_time: str, taken: set[str]) -> datetime:
    """지금부터 1시간 뒤 이후, 다른 글이 없는 가장 빠른 날의 예약 시각 (하루 1편 이하)."""
    slot = datetime.combine(now.astimezone(KST).date(), time.fromisoformat(publish_time), KST)
    while slot < now + timedelta(hours=1) or slot.date().isoformat() in taken:
        slot += timedelta(days=1)
    return slot


def taken_dates(past: list[dict], except_dir: str = "") -> set[str]:
    return {p["schedule_at"][:10] for p in past if p.get("schedule_at") and p["dir"] != except_dir}


def post_dir(root: Path, name: str) -> Path:
    path = root / "posts" / name
    if not re.fullmatch(r"[A-Za-z0-9._\-]+", name) or ".." in name or not (path / "post.md").is_file():
        raise FileNotFoundError(f"posts/ 아래에 그런 글이 없습니다: {name}")
    return path


def save_post(root: Path, draft: dict, meta: dict, disclosure: str) -> Path:
    base = f"{meta['created_at'][:10]}-{draft['slug']}"
    name, n = base, 2
    while (root / "posts" / name).exists():
        name, n = f"{base}-{n}", n + 1
    path = root / "posts" / name
    path.mkdir(parents=True)
    ending = f"\n\n---\n\n{disclosure}" if disclosure else ""
    (path / "post.md").write_text(f"# {draft['title']}\n\n{draft['body_markdown']}{ending}\n", "utf-8")
    write_meta(path, {"title": draft["title"], "slug": draft["slug"], "tags": draft["tags"],
                      "summary": draft["summary"], "images": [], **meta})
    return path


def write_meta(path: Path, meta: dict) -> None:
    (path / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", "utf-8")


def load_post(path: Path) -> dict:
    """PR에서 고친 내용이 우선입니다. 제목과 사진은 post.md에서 다시 읽습니다."""
    meta = json.loads((path / "meta.json").read_text("utf-8"))
    text = (path / "post.md").read_text("utf-8").replace("\r\n", "\n").strip()
    first, _, rest = text.partition("\n")
    if first.startswith("# "):
        meta["title"], text = first[2:].strip(), rest.strip()
    meta["images"] = md.images(text)
    return {**meta, "body_markdown": text}
