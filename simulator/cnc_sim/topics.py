"""MQTT 토픽 정의. 명세: docs/mqtt-topics.md"""

from __future__ import annotations

import re
from dataclasses import dataclass

PREFIX = "sim/cnc"

_VALID_ID = re.compile(r"^[A-Za-z0-9_\-]{1,64}$")


@dataclass(frozen=True)
class Topics:
    machine_id: str

    def __post_init__(self) -> None:
        if not _VALID_ID.match(self.machine_id):
            raise ValueError(
                f"machine_id 는 영문/숫자/_/- 1~64자여야 합니다: {self.machine_id!r}"
            )

    @property
    def base(self) -> str:
        return f"{PREFIX}/{self.machine_id}"

    @property
    def cmd(self) -> str:
        return f"{self.base}/cmd"

    @property
    def ack(self) -> str:
        return f"{self.base}/ack"

    @property
    def state(self) -> str:
        return f"{self.base}/state"

    @property
    def telemetry(self) -> str:
        return f"{self.base}/telemetry"

    @property
    def online(self) -> str:
        return f"{self.base}/online"


ONLINE = "online"
OFFLINE = "offline"
