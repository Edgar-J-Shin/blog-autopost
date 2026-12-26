"""맥 앱(mac-app/)이 읽는 자료. 글 폴더의 paste/에 post.json과 정리한 사진을 둡니다."""
from __future__ import annotations

import json
import shutil
from pathlib import Path


def write_app_data(path: Path, post: dict, body: str, text: str, images: list[dict], issues: list[dict], prepared: Path) -> Path:
    out = path / "paste"
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir()
    if prepared.is_dir():
        shutil.copytree(prepared, out / "images")
    data = {
        "title": post["title"], "tags": post["tags"], "schedule_at": post["schedule_at"],
        "html": body, "text": text,
        "images": [{k: i[k] for k in ("no", "file", "alt")} for i in images],
        "warnings": [i["message"] for i in issues],
    }
    target = out / "post.json"
    target.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", "utf-8")
    return target
