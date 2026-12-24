"""마크다운 해석을 한곳에서. 검사, 변환, 사진 목록이 같은 결과를 봅니다."""
from __future__ import annotations

from urllib.parse import unquote

from markdown_it import MarkdownIt

_parser = MarkdownIt("commonmark").enable(["table", "strikethrough"])


def parse(text: str):
    return _parser.parse(text)


def images(text: str) -> list[dict]:
    """본문에 나온 순서대로 [{"file": ..., "alt": ...}]."""
    return [{"file": unquote(str(c.attrs["src"])), "alt": c.content}
            for t in parse(text) for c in t.children or [] if c.type == "image"]
