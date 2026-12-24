"""Claude API 호출. JSON 스키마에 맞는 답만 받습니다.

키는 환경 변수 ANTHROPIC_API_KEY에서 SDK가 직접 읽습니다.
"""
from __future__ import annotations

import json

import anthropic


class LlmError(RuntimeError):
    pass


def ask_json(client: anthropic.Anthropic, model: dict, system: str, user: str, schema: dict) -> tuple[dict, dict]:
    """(답, 사용량)을 돌려줍니다. 형식이 깨진 답은 버리고 한 번만 다시 요청합니다."""
    params = dict(
        model=model["id"], max_tokens=model["max_tokens"], system=system,
        messages=[{"role": "user", "content": user}],
        output_config={"effort": model["effort"], "format": {"type": "json_schema", "schema": schema}},
    )
    usage = {"model": model["id"], "input_tokens": 0, "output_tokens": 0}
    problem = ""
    for _ in range(2):
        message = _send(client, params, model.get("refusal_fallback"))
        usage["input_tokens"] += message.usage.input_tokens
        usage["output_tokens"] += message.usage.output_tokens
        if message.stop_reason == "refusal":
            category = getattr(message.stop_details, "category", None)
            raise LlmError(f"모델이 이 소재로 글쓰기를 거절했습니다 (분류: {category}). 소재를 확인해 주세요.")
        if message.stop_reason != "end_turn":
            problem = f"stop_reason={message.stop_reason}"
            continue
        texts = [b.text for b in message.content if b.type == "text"]
        try:
            data = json.loads(texts[-1])
        except (IndexError, ValueError):
            problem = "JSON을 읽지 못함"
            continue
        missing = [k for k in schema["required"] if k not in data]
        if not missing:
            usage["cost_usd"] = round((usage["input_tokens"] * model["price_in"]
                                       + usage["output_tokens"] * model["price_out"]) / 1_000_000, 4)
            return data, usage
        problem = f"빠진 항목: {missing}"
    raise LlmError(f"{model['id']}에서 쓸 수 있는 답을 두 번 받지 못했습니다 ({problem}).")


def _send(client: anthropic.Anthropic, params: dict, fallback: bool):
    try:
        if fallback:
            stream = client.beta.messages.stream(**params, betas=["server-side-fallback-2026-07-01"],
                                                 fallbacks="default")
        else:
            stream = client.messages.stream(**params)
        with stream as s:
            return s.get_final_message()
    except anthropic.AuthenticationError as e:
        raise LlmError("ANTHROPIC_API_KEY가 올바르지 않습니다.") from e
    except anthropic.RateLimitError as e:
        raise LlmError("Claude API 사용 한도에 걸렸습니다. 잠시 뒤 다시 실행해 주세요.") from e
    except anthropic.APIStatusError as e:
        raise LlmError(f"Claude API 오류 (HTTP {e.status_code}): {e.message}") from e
    except anthropic.APIConnectionError as e:
        raise LlmError("Claude API에 연결하지 못했습니다.") from e
