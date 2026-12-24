"""텔레그램 알림. 토큰이나 채팅 ID가 없으면 조용히 건너뜁니다."""
from __future__ import annotations

import os

from ..http import request_json


def send(text: str) -> bool:
    token, chat = os.environ.get("TELEGRAM_BOT_TOKEN"), os.environ.get("TELEGRAM_CHAT_ID")
    if not (token and chat):
        print("텔레그램 설정이 없어 알림을 건너뜁니다.")
        return False
    base = os.environ.get("TELEGRAM_API_URL", "https://api.telegram.org").rstrip("/")
    request_json("텔레그램 알림", f"{base}/bot{token}/sendMessage",
                 body={"chat_id": chat, "text": text[:4000], "link_preview_options": {"is_disabled": True}})
    return True
