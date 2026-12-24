"""글감 하나를 고르고 개요를 만듭니다."""
from __future__ import annotations

import json
from pathlib import Path

from ..llm import ask_json

_STR = {"type": "string"}
_STRS = {"type": "array", "items": _STR}
SCHEMA = {
    "type": "object", "additionalProperties": False,
    "required": ["decision", "reason", "topic", "reader", "source_ids", "titles", "sections"],
    "properties": {
        "decision": {"type": "string", "enum": ["write", "skip"]},
        "reason": _STR, "topic": _STR, "reader": _STR, "source_ids": _STRS, "titles": _STRS,
        "sections": {"type": "array", "items": {
            "type": "object", "additionalProperties": False, "required": ["heading", "points"],
            "properties": {"heading": _STR, "points": _STRS}}},
    },
}


def format_sources(items: list[dict]) -> str:
    """소재를 JSON으로 감싸 내용과 지시가 섞이지 않게 합니다."""
    keys = ("id", "type", "date", "text", "files")
    return "<소재>\n" + "\n".join(json.dumps({k: i[k] for k in keys}, ensure_ascii=False) for i in items) + "\n</소재>"


def make_outline(client, root: Path, model: dict, items: list[dict], recent_titles: list[str]) -> tuple[dict, dict]:
    recent = "\n".join(f"- {t}" for t in recent_titles) or "- 없음"
    user = f"{format_sources(items)}\n\n<최근_글>\n{recent}\n</최근_글>\n\n글감 하나를 골라 개요를 만들어 주세요."
    outline, usage = ask_json(client, model, (root / "prompts/outline.md").read_text("utf-8"), user, SCHEMA)
    known = {i["id"] for i in items}
    outline["source_ids"] = [s for s in dict.fromkeys(outline["source_ids"]) if s in known]
    if outline["decision"] == "write" and not outline["source_ids"]:
        # 모델이 소재 id를 잘못 옮기면 어떤 소재를 썼는지 알 수 없으므로 전체를 쓴 것으로 둡니다.
        outline["source_ids"] = [i["id"] for i in items]
    return outline, usage
