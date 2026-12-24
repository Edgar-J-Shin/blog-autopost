"""키·토큰·연락처처럼 보이는 문자열 찾기. 소재를 API로 보내기 전과 글을 저장하기 전에 가립니다."""
from __future__ import annotations

import re

SECRET_PATTERNS = {
    "Claude API 키": r"sk-ant-[A-Za-z0-9_\-]{10,}",
    "sk- 형식 API 키": r"\bsk-(?!ant-)[A-Za-z0-9_\-]{20,}",
    "GitHub 토큰": r"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})",
    "AWS 키": r"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    "Google API 키": r"\bAIza[A-Za-z0-9_\-]{30,}",
    "Slack 토큰": r"\bxox[abprs]-[A-Za-z0-9\-]{10,}",
    "텔레그램 봇 토큰": r"\b\d{8,12}:[A-Za-z0-9_\-]{30,}",
    "JWT": r"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{5,}",
    "비공개 키": r"-----BEGIN [A-Z ]*PRIVATE KEY-----(?:.*?-----END [A-Z ]*PRIVATE KEY-----)?",
    "비밀번호·키 값": r"(?i)\b[\w\-]*(?:api[_\-]?key|secret|token|passwd|password)[\w\-]*[\"']?\s*[:=]\s*[\"']?"
                 r"(?=[A-Za-z0-9_\-+/=.]*\d)[A-Za-z0-9_\-+/=.]{16,}",
}
PERSONAL_PATTERNS = {
    "이메일 주소": r"\b(?!git@|[^@\s]+@example\.|[^@\s]*noreply)[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}\b",
    "휴대전화 번호": r"\b01[016789][\- ]?\d{3,4}[\- ]?\d{4}\b",
}
_ALL = {name: re.compile(p, re.S) for name, p in {**SECRET_PATTERNS, **PERSONAL_PATTERNS}.items()}


def find(text: str) -> list[str]:
    """발견한 종류의 이름만 돌려줍니다. 값은 로그나 PR에 남기지 않습니다."""
    return [name for name, rx in _ALL.items() if rx.search(text)]


def redact(text: str) -> str:
    for name, rx in _ALL.items():
        text = rx.sub(f"[가림: {name}]", text)
    return text
