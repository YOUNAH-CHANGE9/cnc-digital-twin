"""가상 CNC 설비의 상태 머신과 간단한 물리/센서 모델.

MQTT 와 무관한 순수 로직이라 브로커 없이 단위 테스트할 수 있습니다.
시간은 step(dt) 로만 진행됩니다.

상태 전이:
    IDLE --start--> STARTING --(목표 RPM 도달)--> RUNNING
    STARTING/RUNNING --stop--> STOPPING --(0 rpm)--> IDLE
    (모든 상태) --과열--> ALARM --(0 rpm, 냉각 후 reset)--> IDLE
"""

from __future__ import annotations

import math
import random
import time
from dataclasses import dataclass
from enum import Enum
from typing import Callable

from .commands import Action, Command


class Status(str, Enum):
    IDLE = "IDLE"
    STARTING = "STARTING"
    RUNNING = "RUNNING"
    STOPPING = "STOPPING"
    ALARM = "ALARM"


ALARM_OVER_TEMPERATURE = "OVER_TEMPERATURE"


@dataclass
class MachineConfig:
    max_rpm: float = 12000.0
    accel_rpm_per_s: float = 1500.0
    alarm_decel_rpm_per_s: float = 4000.0
    default_target_rpm: float = 3000.0
    ambient_temp_c: float = 25.0
    # 최고 RPM 에서 평형 상태일 때의 온도 상승폭 (25 + 70 = 95℃ → 장시간 최고속이면 알람)
    max_temp_rise_c: float = 70.0
    thermal_tau_s: float = 30.0
    alarm_temp_c: float = 80.0
    reset_hysteresis_c: float = 5.0
    rpm_tolerance: float = 1.0


@dataclass(frozen=True)
class CommandResult:
    ok: bool
    error: str | None = None
    message: str | None = None


OK = CommandResult(ok=True)


def _fail(code: str, message: str) -> CommandResult:
    return CommandResult(ok=False, error=code, message=message)


def _approach(current: float, target: float, max_delta: float) -> float:
    if abs(target - current) <= max_delta:
        return target
    return current + math.copysign(max_delta, target - current)


def _now_ms() -> int:
    return int(time.time() * 1000)


class CncMachine:
    def __init__(
        self,
        config: MachineConfig | None = None,
        rng: random.Random | None = None,
        clock_ms: Callable[[], int] = _now_ms,
    ) -> None:
        self.config = config or MachineConfig()
        self._rng = rng or random.Random()
        self._clock_ms = clock_ms
        self.status = Status.IDLE
        self.rpm = 0.0
        self.target_rpm = self.config.default_target_rpm
        self.temperature = self.config.ambient_temp_c
        self.alarm: str | None = None
        self._rpm_rate = 0.0  # rpm/s, 부하/진동 계산용

    # ------------------------------------------------------------------ 명령
    def apply(self, cmd: Command) -> CommandResult:
        if cmd.action is Action.START:
            return self.start()
        if cmd.action is Action.STOP:
            return self.stop()
        if cmd.action is Action.SET_RPM:
            assert cmd.value is not None
            return self.set_target_rpm(cmd.value)
        if cmd.action is Action.RESET:
            return self.reset()
        return _fail("UNKNOWN_ACTION", str(cmd.action))  # pragma: no cover

    def start(self) -> CommandResult:
        if self.status is Status.ALARM:
            return _fail("ALARM_ACTIVE", "알람 상태입니다. reset 후 가동하세요")
        if self.target_rpm <= 0:
            return _fail("TARGET_RPM_ZERO", "목표 RPM 이 0 입니다")
        if self.status in (Status.STARTING, Status.RUNNING):
            return OK
        self.status = Status.STARTING
        return OK

    def stop(self) -> CommandResult:
        if self.status in (Status.STARTING, Status.RUNNING):
            self.status = Status.STOPPING
        return OK  # IDLE/STOPPING/ALARM 에서는 이미 정지 중이므로 그대로 성공

    def set_target_rpm(self, value: float) -> CommandResult:
        if not (0 <= value <= self.config.max_rpm):
            return _fail(
                "RPM_OUT_OF_RANGE",
                f"RPM 은 0 ~ {self.config.max_rpm:.0f} 범위여야 합니다",
            )
        self.target_rpm = float(value)
        if self.target_rpm == 0 and self.status in (Status.STARTING, Status.RUNNING):
            self.status = Status.STOPPING
        # RUNNING 중 목표 변경 시 상태는 RUNNING 유지, rpm 이 targetRpm 으로 가감속
        return OK

    def reset(self) -> CommandResult:
        if self.status is not Status.ALARM:
            return OK
        if self.rpm > self.config.rpm_tolerance:
            return _fail("RPM_NOT_ZERO", "주축이 완전히 정지한 뒤 reset 하세요")
        limit = self.config.alarm_temp_c - self.config.reset_hysteresis_c
        if self.temperature >= limit:
            return _fail(
                "TEMPERATURE_HIGH", f"온도가 {limit:.0f}℃ 미만으로 내려간 뒤 reset 하세요"
            )
        self.alarm = None
        self.status = Status.IDLE
        return OK

    # ------------------------------------------------------------------ 시뮬레이션
    def step(self, dt: float) -> None:
        if dt <= 0:
            return
        cfg = self.config

        if self.status in (Status.STARTING, Status.RUNNING):
            desired = self.target_rpm
        else:
            desired = 0.0
        rate = cfg.alarm_decel_rpm_per_s if self.status is Status.ALARM else cfg.accel_rpm_per_s

        prev = self.rpm
        self.rpm = _approach(self.rpm, desired, rate * dt)
        self._rpm_rate = (self.rpm - prev) / dt

        # 1차 지연 열 모델: 평형 온도는 RPM^2 에 비례
        ratio = self.rpm / cfg.max_rpm
        t_eq = cfg.ambient_temp_c + cfg.max_temp_rise_c * ratio * ratio
        self.temperature += (t_eq - self.temperature) * (1 - math.exp(-dt / cfg.thermal_tau_s))

        if self.status is Status.STARTING and self._at_target():
            self.rpm = self.target_rpm
            self.status = Status.RUNNING
        elif self.status is Status.STOPPING and self.rpm <= cfg.rpm_tolerance:
            self.rpm = 0.0
            self.status = Status.IDLE

        if self.status is not Status.ALARM and self.temperature >= cfg.alarm_temp_c:
            self.status = Status.ALARM
            self.alarm = ALARM_OVER_TEMPERATURE

    def _at_target(self) -> bool:
        return abs(self.rpm - self.target_rpm) <= self.config.rpm_tolerance

    # ------------------------------------------------------------------ 출력
    def state(self) -> dict:
        return {
            "status": self.status.value,
            "targetRpm": round(self.target_rpm, 1),
            "alarm": self.alarm,
            "ts": self._clock_ms(),
        }

    def state_key(self) -> tuple:
        """상태 변경 감지용 (ts 제외)."""
        return (self.status, round(self.target_rpm, 1), self.alarm)

    def telemetry(self) -> dict:
        cfg = self.config
        ratio = self.rpm / cfg.max_rpm
        accel_ratio = min(1.0, abs(self._rpm_rate) / cfg.accel_rpm_per_s)
        spinning = self.rpm > cfg.rpm_tolerance
        g = self._rng.gauss

        load = 5.0 + 35.0 * ratio + 20.0 * accel_ratio
        vibration = 0.1 + 2.4 * ratio**1.5 + 0.6 * accel_ratio
        vibration += max(0.0, self.temperature - 60.0) * 0.05  # 과열 시 진동 증가
        if spinning:
            load += g(0, 1.0)
            vibration += g(0, 0.05)
        temperature = self.temperature + g(0, 0.05)

        return {
            "rpm": round(self.rpm, 1),
            "targetRpm": round(self.target_rpm, 1),
            "spindleLoad": round(max(0.0, min(100.0, load)), 2),
            "temperature": round(temperature, 2),
            "vibration": round(max(0.0, vibration), 3),
            "status": self.status.value,
            "ts": self._clock_ms(),
        }
