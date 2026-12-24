"""개요와 소재로 본문을 씁니다. 검사에 걸리면 문제 목록을 주고 다시 쓰게 합니다."""
from __future__ import annotations

import json
import re
from pathlib import Path

from ..llm import ask_json
from .outline import format_sources

_STR = {"type": "string"}
SCHEMA = {
    "type": "object", "additionalProperties": False,
    "required": ["title", "slug", "tags", "summary", "body_markdown"],
    "properties": {"title": _STR, "slug": _STR, "tags": {"type": "array", "items": _STR},
                   "summary": _STR, "body_markdown": _STR},
}


def style_examples(root: Path) -> str:
    files = [p for p in sorted((root / "style").glob("*")) if p.suffix in {".md", ".txt"} and p.name != "README.md"]
    return "\n\n".join(f"<문체_예시>\n{p.read_text('utf-8').strip()}\n</문체_예시>" for p in files[:3])


def write_draft(client, root: Path, model: dict, outline: dict, items: list[dict], length: tuple[int, int],
                previous: dict | None = None, problems: list[str] | None = None) -> tuple[dict, dict]:
    chosen = [i for i in items if i["id"] in outline["source_ids"]]
    plan = {k: outline[k] for k in ("topic", "reader", "titles", "sections")}
    parts = [style_examples(root), format_sources(chosen),
             f"<개요>\n{json.dumps(plan, ensure_ascii=False, indent=1)}\n</개요>"]
    ask = f"개요대로 글을 써 주세요. 코드 블록을 뺀 본문은 공백 포함 {length[0]:,}~{length[1]:,}자입니다."
    if previous:
        parts.append(f"<이전_초안>\n{json.dumps(previous, ensure_ascii=False)}\n</이전_초안>")
        ask += "\n이전 초안이 아래 검사에 걸렸습니다. 문제를 모두 고친 전체 글을 다시 써 주세요.\n" + \
               "\n".join(f"- {p}" for p in problems or [])
    user = "\n\n".join(p for p in parts + [ask] if p)
    data, usage = ask_json(client, model, (root / "prompts/draft.md").read_text("utf-8"), user, SCHEMA)
    return normalize(data), usage


def normalize(d: dict) -> dict:
    slug = re.sub(r"[^a-z0-9]+", "-", d["slug"].lower()).strip("-")[:50].strip("-") or "post"
    tags = [re.sub(r"[#\s]", "", t) for t in d["tags"]]
    return {"title": " ".join(d["title"].split()), "slug": slug,
            "tags": list(dict.fromkeys(t for t in tags if t))[:10],
            "summary": " ".join(d["summary"].split()), "body_markdown": d["body_markdown"].strip()}
