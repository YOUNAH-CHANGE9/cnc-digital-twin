"""CncMachine 단위 테스트 - 브로커 없이 가상 시간으로 실행."""

import random

import pytest

from cnc_sim.commands import Action, Command
from cnc_sim.machine import ALARM_OVER_TEMPERATURE, CncMachine, MachineConfig, Status


def make(**overrides) -> CncMachine:
    return CncMachine(MachineConfig(**overrides), rng=random.Random(42), clock_ms=lambda: 1000)


def run_for(m: CncMachine, seconds: float, dt: float = 0.1) -> None:
    for _ in range(round(seconds / dt)):
        m.step(dt)


def test_initial_state():
    m = make()
    assert m.status is Status.IDLE
    assert m.rpm == 0
    assert m.target_rpm == 3000
    assert m.temperature == 25


def test_start_ramps_up_then_running():
    m = make(accel_rpm_per_s=1500)
    assert m.start().ok
    assert m.status is Status.STARTING
    run_for(m, 1.0)
    assert m.status is Status.STARTING
    assert m.rpm == pytest.approx(1500, abs=1)
    run_for(m, 1.1)
    assert m.status is Status.RUNNING
    assert m.rpm == 3000


def test_stop_ramps_down_to_idle():
    m = make()
    m.start()
    run_for(m, 3)
    assert m.stop().ok
    assert m.status is Status.STOPPING
    run_for(m, 1)
    assert 0 < m.rpm < 3000
    run_for(m, 2)
    assert m.status is Status.IDLE
    assert m.rpm == 0


def test_set_rpm_while_running_changes_rpm_and_stays_running():
    m = make()
    m.start()
    run_for(m, 3)
    assert m.set_target_rpm(6000).ok
    assert m.status is Status.RUNNING
    run_for(m, 1)
    assert m.rpm == pytest.approx(4500, abs=1)
    run_for(m, 1.5)
    assert m.rpm == 6000
    m.set_target_rpm(1000)
    run_for(m, 4)
    assert m.rpm == 1000
    assert m.status is Status.RUNNING


def test_set_rpm_while_idle_is_applied_on_next_start():
    m = make()
    assert m.set_target_rpm(4500).ok
    assert m.status is Status.IDLE
    run_for(m, 1)
    assert m.rpm == 0
    m.start()
    run_for(m, 4)
    assert m.rpm == 4500


@pytest.mark.parametrize("value", [-1, 12000.1, 50000])
def test_set_rpm_out_of_range_rejected(value):
    m = make()
    r = m.set_target_rpm(value)
    assert not r.ok
    assert r.error == "RPM_OUT_OF_RANGE"
    assert m.target_rpm == 3000


@pytest.mark.parametrize("value", [0, 12000])
def test_set_rpm_boundaries_accepted(value):
    assert make().set_target_rpm(value).ok


def test_set_rpm_zero_while_running_stops():
    m = make()
    m.start()
    run_for(m, 3)
    m.set_target_rpm(0)
    assert m.status is Status.STOPPING
    run_for(m, 3)
    assert m.status is Status.IDLE


def test_start_with_zero_target_rejected():
    m = make()
    m.set_target_rpm(0)
    r = m.start()
    assert not r.ok and r.error == "TARGET_RPM_ZERO"
    assert m.status is Status.IDLE


def test_start_and_stop_are_idempotent():
    m = make()
    assert m.stop().ok and m.status is Status.IDLE
    m.start()
    assert m.start().ok and m.status is Status.STARTING
    m.stop()
    assert m.stop().ok and m.status is Status.STOPPING


def test_restart_during_stopping():
    m = make()
    m.start()
    run_for(m, 3)
    m.stop()
    run_for(m, 1)
    m.start()
    assert m.status is Status.STARTING
    run_for(m, 2)
    assert m.status is Status.RUNNING


def test_temperature_rises_with_rpm_and_cools_when_idle():
    m = make()
    m.set_target_rpm(10000)
    m.start()
    run_for(m, 30)
    hot = m.temperature
    assert hot > 40
    m.stop()
    run_for(m, 60)
    assert m.temperature < hot - 10


def test_over_temperature_alarm_and_reset_flow():
    m = make(thermal_tau_s=5)
    m.set_target_rpm(12000)
    m.start()
    for _ in range(2000):
        m.step(0.1)
        if m.status is Status.ALARM:
            break
    assert m.status is Status.ALARM
    assert m.alarm == ALARM_OVER_TEMPERATURE

    # 알람 중 가동 불가
    r = m.start()
    assert not r.ok and r.error == "ALARM_ACTIVE"

    # 주축이 도는 동안 reset 불가
    r = m.reset()
    assert not r.ok and r.error == "RPM_NOT_ZERO"

    # 비상 감속(4000 rpm/s)으로 정지 → 정지해도 아직 뜨거우면 reset 불가
    run_for(m, 3.1)
    assert m.rpm == 0
    if m.temperature >= 75:
        r = m.reset()
        assert not r.ok and r.error == "TEMPERATURE_HIGH"

    run_for(m, 30)
    assert m.reset().ok
    assert m.status is Status.IDLE
    assert m.alarm is None
    assert m.start().ok


def test_reset_when_not_alarm_is_noop_ok():
    m = make()
    assert m.reset().ok
    assert m.status is Status.IDLE


def test_apply_dispatches_commands():
    m = make()
    assert m.apply(Command(Action.SET_RPM, value=5000)).ok
    assert m.apply(Command(Action.START)).ok
    assert m.status is Status.STARTING
    assert m.apply(Command(Action.STOP)).ok
    assert m.status is Status.STOPPING
    assert m.apply(Command(Action.RESET)).ok
    assert m.target_rpm == 5000


def test_step_ignores_non_positive_dt():
    m = make()
    m.start()
    m.step(0)
    m.step(-1)
    assert m.rpm == 0


def test_telemetry_fields_and_ranges():
    m = make()
    m.start()
    run_for(m, 1)
    t = m.telemetry()
    assert set(t) == {"rpm", "targetRpm", "spindleLoad", "temperature", "vibration", "status", "ts"}
    assert t["status"] == "STARTING"
    assert t["targetRpm"] == 3000
    assert 0 <= t["spindleLoad"] <= 100
    assert t["vibration"] >= 0
    assert t["ts"] == 1000


def test_load_and_vibration_increase_with_rpm():
    slow, fast = make(), make()
    slow.set_target_rpm(1000)
    fast.set_target_rpm(11000)
    for m in (slow, fast):
        m.start()
        run_for(m, 10)
    assert fast.telemetry()["spindleLoad"] > slow.telemetry()["spindleLoad"] + 15
    assert fast.telemetry()["vibration"] > slow.telemetry()["vibration"] + 1


def test_state_payload_and_change_key():
    m = make()
    k0 = m.state_key()
    assert m.state() == {"status": "IDLE", "targetRpm": 3000, "alarm": None, "ts": 1000}
    m.step(0.1)
    assert m.state_key() == k0  # 변화 없음
    m.set_target_rpm(4000)
    assert m.state_key() != k0
