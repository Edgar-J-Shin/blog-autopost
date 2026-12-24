"""코드로 할 수 있는 검사. AI 사실 검사는 2단계에서 더합니다."""
from __future__ import annotations

import re
import urllib.parse
from datetime import datetime, timedelta

from .. import md
from . import secrets

URL = re.compile(r"https?://[^\s<>()\[\]\"'`]+")


def _issue(code: str, message: str, retry: bool = True) -> dict:
    return {"code": code, "message": message, "retry": retry}


def _clean(url: str) -> str:
    return url.rstrip(".,;:!?…·'\"").rstrip("/")


def _links(body: str) -> set[str]:
    """마크다운 링크와 그냥 적힌 주소. 코드 블록 안의 예시 주소는 뺍니다."""
    found = set()
    for token in md.parse(body):
        for child in token.children or []:
            if child.type == "link_open":
                found.add(str(child.attrs["href"]))
            elif child.type == "text":
                found.update(URL.findall(child.content))
    return {_clean(u) for u in found if u.startswith("http")}


def prose(body: str) -> str:
    return re.sub(r"^(```|~~~).*?^\1\s*$", "", body, flags=re.S | re.M).strip()


def _similar(a: str, b: str) -> float:
    def grams(s):
        s = re.sub(r"\W", "", s.lower())
        return {s[i:i + 2] for i in range(len(s) - 1)}
    x, y = grams(a), grams(b)
    return len(x & y) / len(x | y) if x and y else 0.0


def lint(post: dict, cfg: dict, *, sources: list[dict], past: list[dict], now: datetime,
         image_files: set[str] = frozenset()) -> list[dict]:
    body, issues = post["body_markdown"], []
    everything = "\n".join([post["title"], post["summary"], " ".join(post["tags"]), body])

    length = len(prose(body))
    if not cfg["min_chars"] <= length <= cfg["max_chars"]:
        issues.append(_issue("length", f"본문이 {length:,}자입니다 (기준 {cfg['min_chars']:,}~{cfg['max_chars']:,}자)."))

    tokens = md.parse(body)
    if sum(t.type == "heading_open" and t.tag == "h2" for t in tokens) < cfg["min_sections"]:
        issues.append(_issue("sections", f"## 제목이 {cfg['min_sections']}개보다 적습니다."))
    if any(t.type == "heading_open" and t.tag == "h1" for t in tokens):
        issues.append(_issue("h1", "본문 안에 # 제목이 있습니다. ## 부터 써야 합니다."))
    if any(t.type == "html_block" or any(c.type == "html_inline" for c in t.children or []) for t in tokens):
        issues.append(_issue("html", "본문에 HTML 태그가 있습니다."))

    known = {_clean(u) for s in sources for u in URL.findall(s.get("text", ""))}
    domains = cfg.get("allowed_link_domains") or []
    for url in sorted(_links(body) - known):
        host = urllib.parse.urlsplit(url).hostname or ""
        if not any(host == d or host.endswith("." + d) for d in domains):
            issues.append(_issue("link", f"소재에 없는 링크입니다: {url}"))

    for name in secrets.find(everything):
        issues.append(_issue("secret", f"{name}처럼 보이는 문자열이 있습니다."))
    for word in cfg.get("banned_words") or []:
        if word.lower() in everything.lower():
            issues.append(_issue("banned", f'금지어가 있습니다: "{word}"'))

    since = now - timedelta(days=cfg["duplicate_days"])
    for p in past:
        if datetime.fromisoformat(p["created_at"]) >= since:
            score = _similar(post["title"], p["title"])
            if score >= cfg["duplicate_threshold"]:
                issues.append(_issue("duplicate", f'최근 글과 제목이 비슷합니다: "{p["title"]}" ({score:.0%})', retry=False))

    for image in md.images(body):
        if image["file"] not in image_files:
            issues.append(_issue("image", f"사진 파일이 없습니다: {image['file']}"))

    holes = re.findall(r"\[(?:확인 필요|가림)[^\]]*\]", everything)
    if holes:
        issues.append(_issue("todo", f"직접 채우거나 지울 곳이 {len(holes)}군데 있습니다: " + ", ".join(holes[:5]), retry=False))
    return issues
