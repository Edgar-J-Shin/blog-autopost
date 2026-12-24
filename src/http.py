"""표준 라이브러리만 쓰는 작은 JSON 요청 함수.

오류 메시지에 주소를 넣지 않습니다. 텔레그램 주소에는 봇 토큰이 들어 있기 때문입니다.
"""
from __future__ import annotations

import json
import time
import urllib.error
import urllib.request


class HttpError(RuntimeError):
    def __init__(self, what: str, status: int | None, detail: str):
        super().__init__(f"{what} 실패 (HTTP {status or '연결 오류'}): {detail}")
        self.status = status


def request_json(what: str, url: str, *, headers: dict | None = None, body: dict | None = None,
                 timeout: float = 30, retries: int = 2):
    data = json.dumps(body).encode() if body is not None else None
    all_headers = {"User-Agent": "blog-autopost", **(headers or {})}
    if data:
        all_headers["Content-Type"] = "application/json"
    for attempt in range(retries + 1):
        try:
            req = urllib.request.Request(url, data=data, headers=all_headers)
            with urllib.request.urlopen(req, timeout=timeout) as res:
                return json.loads(res.read() or b"null")
        except urllib.error.HTTPError as e:
            try:
                payload = json.loads(e.read())
                detail = payload.get("message") or payload.get("description") or ""
            except (ValueError, AttributeError):
                detail = ""
            error = HttpError(what, e.code, detail or e.reason)
            retryable = e.code == 429 or e.code >= 500
        except (urllib.error.URLError, TimeoutError) as e:
            error = HttpError(what, None, type(getattr(e, "reason", e)).__name__)
            retryable = True
        if not retryable or attempt == retries:
            raise error
        time.sleep(2 ** attempt)
