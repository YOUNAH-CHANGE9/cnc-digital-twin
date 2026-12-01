"""제어 명령 페이로드 파싱/검증."""

from __future__ import annotations

import json
import math
from dataclasses import dataclass
from enum import Enum


class Action(str, Enum):
    START = "start"
    STOP = "stop"
    SET_RPM = "set_rpm"
    RESET = "reset"


@dataclass(frozen=True)
class Command:
    action: Action
    id: str | None = None
    value: float | None = None


class CommandError(Exception):
    """명령을 해석할 수 없을 때. code 는 ack 의 error 필드로 그대로 전달됩니다."""

    def __init__(self, code: str, message: str, cmd_id: str | None = None) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.cmd_id = cmd_id


def parse_command(payload: bytes | str) -> Command:
    if isinstance(payload, bytes):
        try:
            payload = payload.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise CommandError("INVALID_JSON", "UTF-8 이 아닌 페이로드") from exc

    try:
        data = json.loads(payload)
    except (json.JSONDecodeError, TypeError) as exc:
        raise CommandError("INVALID_JSON", "JSON 형식이 아닙니다") from exc

    if not isinstance(data, dict):
        raise CommandError("INVALID_PAYLOAD", "JSON 객체여야 합니다")

    raw_id = data.get("id")
    if raw_id is None:
        cmd_id = None
    elif isinstance(raw_id, (str, int)) and not isinstance(raw_id, bool):
        cmd_id = str(raw_id)[:64]
    else:
        raise CommandError("INVALID_PAYLOAD", "id 는 문자열이어야 합니다")

    raw_action = data.get("action")
    try:
        action = Action(raw_action)
    except ValueError as exc:
        raise CommandError(
            "UNKNOWN_ACTION", f"알 수 없는 action: {raw_action!r}", cmd_id
        ) from exc

    value: float | None = None
    if action is Action.SET_RPM:
        raw_value = data.get("value")
        if (
            isinstance(raw_value, bool)
            or not isinstance(raw_value, (int, float))
            or not math.isfinite(raw_value)
        ):
            raise CommandError("INVALID_VALUE", "value 는 숫자여야 합니다", cmd_id)
        value = float(raw_value)

    return Command(action=action, id=cmd_id, value=value)
