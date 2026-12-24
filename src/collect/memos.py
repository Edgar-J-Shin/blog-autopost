"""memos/ 폴더의 아직 쓰지 않은 메모를 읽습니다."""
from __future__ import annotations

import os
import urllib.parse
from pathlib import Path


def collect_memos(root: Path, used: set[str]) -> list[dict]:
    items = []
    for path in sorted((root / "memos").glob("**/*")):
        if path.suffix.lower() not in {".md", ".txt"} or path.name.startswith("_") or path.name == "README.md":
            continue
        rel = path.relative_to(root).as_posix()
        text = path.read_text("utf-8").strip()
        if f"memo:{rel}" in used or not text:
            continue
        repo, server = os.environ.get("GITHUB_REPOSITORY"), os.environ.get("GITHUB_SERVER_URL", "https://github.com")
        url = f"{server}/{repo}/blob/HEAD/{urllib.parse.quote(rel)}" if repo else rel
        items.append({"id": f"memo:{rel}", "type": "memo", "date": None, "label": path.name,
                      "text": text, "files": [], "url": url})
    return items
