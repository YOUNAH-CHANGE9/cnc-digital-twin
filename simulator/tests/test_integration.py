"""실제 Mosquitto 브로커를 통한 명령 → 상태/센서 왕복 검증."""

from __future__ import annotations

import os
import subprocess
import sys
import time
from pathlib import Path

import pytest

from cnc_sim.topics import Topics

from .conftest import WS_PORT, Recorder

pytestmark = pytest.mark.integration

SIM_DIR = Path(__file__).resolve().parents[1]


def test_initial_retained_state_and_online(simulator, recorder, machine_id):
    t = Topics(machine_id)
    state = recorder.wait_json(t.state)
    assert state["status"] == "IDLE"
    assert state["targetRpm"] == 3000
    assert state["alarm"] is None


def test_start_ack_and_reaches_running(simulator, recorder, machine_id):
    t = Topics(machine_id)
    recorder.send(t.cmd, {"id": "c1", "action": "set_rpm", "value": 6000})
    recorder.send(t.cmd, {"id": "c2", "action": "start"})

    assert recorder.wait_json(t.ack, lambda a: a["id"] == "c1")["ok"] is True
    ack = recorder.wait_json(t.ack, lambda a: a["id"] == "c2")
    assert ack == {**ack, "ok": True, "action": "start"}

    recorder.wait_json(t.state, lambda s: s["status"] == "STARTING")
    recorder.wait_json(t.state, lambda s: s["status"] == "RUNNING" and s["targetRpm"] == 6000)
    tel = recorder.wait_json(t.telemetry, lambda d: d["rpm"] == 6000)
    assert tel["status"] == "RUNNING"
    assert tel["temperature"] > 20


def test_stop_returns_to_idle(simulator, recorder, machine_id):
    t = Topics(machine_id)
    recorder.send(t.cmd, {"id": "s1", "action": "start"})
    recorder.wait_json(t.state, lambda s: s["status"] == "RUNNING")
    recorder.send(t.cmd, {"id": "s2", "action": "stop"})
    assert recorder.wait_json(t.ack, lambda a: a["id"] == "s2")["ok"] is True
    recorder.wait_json(t.state, lambda s: s["status"] == "STOPPING")
    recorder.wait_json(t.state, lambda s: s["status"] == "IDLE")
    recorder.wait_json(t.telemetry, lambda d: d["rpm"] == 0 and d["status"] == "IDLE")


def test_out_of_range_rpm_rejected(simulator, recorder, machine_id):
    t = Topics(machine_id)
    recorder.send(t.cmd, {"id": "r1", "action": "set_rpm", "value": 99999})
    ack = recorder.wait_json(t.ack, lambda a: a["id"] == "r1")
    assert ack["ok"] is False
    assert ack["error"] == "RPM_OUT_OF_RANGE"
    tel = recorder.wait_json(t.telemetry)
    assert tel["targetRpm"] == 3000


@pytest.mark.parametrize(
    "payload, code",
    [
        (b"garbage{", "INVALID_JSON"),
        (b'{"id":"u1","action":"warp"}', "UNKNOWN_ACTION"),
        (b'{"id":"u2","action":"set_rpm","value":"fast"}', "INVALID_VALUE"),
    ],
)
def test_malformed_commands_get_error_ack_and_sim_survives(simulator, recorder, machine_id, payload, code):
    t = Topics(machine_id)
    recorder.send(t.cmd, payload)
    ack = recorder.wait_json(t.ack, lambda a: a.get("error") == code)
    assert ack["ok"] is False
    # 잘못된 명령 뒤에도 정상 명령 처리
    recorder.send(t.cmd, {"id": "after", "action": "start"})
    assert recorder.wait_json(t.ack, lambda a: a["id"] == "after")["ok"] is True


def test_telemetry_rate(simulator, recorder, machine_id):
    t = Topics(machine_id)
    recorder.wait_for(t.telemetry)
    start = len(recorder.messages[t.telemetry])
    time.sleep(2.0)
    count = len(recorder.messages[t.telemetry]) - start
    assert 34 <= count <= 46, f"20Hz 기대, 2초 동안 {count}개"


def test_late_subscriber_gets_retained_state(simulator, recorder, machine_id, broker):
    t = Topics(machine_id)
    recorder.send(t.cmd, {"id": "l1", "action": "set_rpm", "value": 7777})
    recorder.wait_json(t.state, lambda s: s["targetRpm"] == 7777)

    late = Recorder(*broker)
    try:
        late.subscribe(t.state)
        late.subscribe(t.online)
        msg = late.wait_for(t.state)
        assert msg.retain
        assert late.wait_json(t.state)["targetRpm"] == 7777
        assert late.wait_for(t.online).payload == b"online"
    finally:
        late.close()


def test_websocket_listener_round_trip(simulator, recorder, machine_id, broker):
    """브라우저(React)가 사용하는 WebSocket 리스너(9001) 경로 검증."""
    t = Topics(machine_id)
    ws = Recorder(broker[0], WS_PORT, transport="websockets")
    try:
        ws.subscribe(f"{t.base}/#")
        ws.wait_json(t.state)  # retained 상태 수신
        ws.send(t.cmd, {"id": "ws1", "action": "start"})
        assert ws.wait_json(t.ack, lambda a: a["id"] == "ws1")["ok"] is True
        ws.wait_json(t.telemetry, lambda d: d["status"] in ("STARTING", "RUNNING"))
    finally:
        ws.close()


def test_graceful_shutdown_publishes_offline(simulator, recorder, machine_id):
    t = Topics(machine_id)
    simulator.stop()
    recorder.wait_for(t.online, lambda m: m.payload == b"offline")


def _spawn_sim(machine_id: str, host: str, port: int) -> subprocess.Popen:
    return subprocess.Popen(
        [sys.executable, "-m", "cnc_sim", "--host", host, "--port", str(port),
         "--machine-id", machine_id, "--log-level", "WARNING"],
        cwd=SIM_DIR,
        env={**os.environ, "PYTHONUNBUFFERED": "1"},
    )


def test_last_will_offline_when_process_killed(recorder, machine_id, broker):
    """프로세스가 강제 종료되면 브로커가 Last Will 로 offline 을 발행해야 한다."""
    t = Topics(machine_id)
    proc = _spawn_sim(machine_id, *broker)
    try:
        recorder.wait_for(t.online, lambda m: m.payload == b"online", timeout=10)
        recorder.wait_json(t.telemetry, timeout=5)
        proc.kill()  # SIGKILL / TerminateProcess - 정상 종료 루틴 없음
        proc.wait(5)
        recorder.wait_for(t.online, lambda m: m.payload == b"offline", timeout=20)
    finally:
        if proc.poll() is None:
            proc.kill()


def test_cli_process_full_cycle(recorder, machine_id, broker):
    """python -m cnc_sim 실제 실행 + send_cmd CLI 로 가동/정지."""
    t = Topics(machine_id)
    proc = _spawn_sim(machine_id, *broker)
    base = [sys.executable, "-m", "cnc_sim.tools.send_cmd", "--host", broker[0],
            "--port", str(broker[1]), "--machine-id", machine_id]
    try:
        recorder.wait_for(t.online, lambda m: m.payload == b"online", timeout=10)
        r = subprocess.run(base + ["set_rpm", "1500"], cwd=SIM_DIR, capture_output=True, text=True, timeout=10)
        assert r.returncode == 0, r.stdout + r.stderr
        r = subprocess.run(base + ["start"], cwd=SIM_DIR, capture_output=True, text=True, timeout=10)
        assert r.returncode == 0, r.stdout + r.stderr
        recorder.wait_json(t.state, lambda s: s["status"] == "RUNNING", timeout=5)
        r = subprocess.run(base + ["set_rpm", "20000"], cwd=SIM_DIR, capture_output=True, text=True, timeout=10)
        assert r.returncode == 1 and "RPM_OUT_OF_RANGE" in r.stdout
        r = subprocess.run(base + ["stop"], cwd=SIM_DIR, capture_output=True, text=True, timeout=10)
        assert r.returncode == 0
        recorder.wait_json(t.state, lambda s: s["status"] == "IDLE", timeout=5)
    finally:
        proc.terminate()
        proc.wait(5)
