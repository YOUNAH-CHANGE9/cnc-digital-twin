"""통합 테스트 공용 픽스처. 브로커가 없으면 integration 테스트는 skip 됩니다."""

from __future__ import annotations

import json
import os
import socket
import threading
import time
import uuid
from collections import defaultdict

import paho.mqtt.client as mqtt
import pytest
from paho.mqtt.enums import CallbackAPIVersion

from cnc_sim.machine import CncMachine, MachineConfig
from cnc_sim.mqtt_bridge import SimulatorBridge
from cnc_sim.topics import Topics

HOST = os.getenv("MQTT_HOST", "127.0.0.1")
PORT = int(os.getenv("MQTT_PORT", "1883"))
WS_PORT = int(os.getenv("MQTT_WS_PORT", "9001"))


def _port_open(host: str, port: int) -> bool:
    try:
        with socket.create_connection((host, port), timeout=1):
            return True
    except OSError:
        return False


@pytest.fixture(scope="session")
def broker():
    if not _port_open(HOST, PORT):
        pytest.skip(f"MQTT 브로커 없음 ({HOST}:{PORT}) - scripts/start-broker 실행 후 재시도")
    return HOST, PORT


class Recorder:
    """구독한 메시지를 토픽별로 모으고, 조건이 만족될 때까지 기다리는 테스트용 클라이언트."""

    def __init__(self, host: str, port: int, transport: str = "tcp") -> None:
        self.messages: dict[str, list[mqtt.MQTTMessage]] = defaultdict(list)
        self._cond = threading.Condition()
        self._subscribed = threading.Event()
        self.client = mqtt.Client(CallbackAPIVersion.VERSION2, transport=transport)
        self.client.on_message = self._on_message
        self.client.on_subscribe = lambda *a: self._subscribed.set()
        self.client.connect(host, port, keepalive=10)
        self.client.loop_start()

    def _on_message(self, client, userdata, msg) -> None:
        with self._cond:
            self.messages[msg.topic].append(msg)
            self._cond.notify_all()

    def subscribe(self, topic: str) -> None:
        self._subscribed.clear()
        self.client.subscribe(topic, qos=1)
        assert self._subscribed.wait(3), "구독 실패"

    def json(self, topic: str) -> list[dict]:
        with self._cond:
            return [json.loads(m.payload) for m in self.messages[topic] if m.payload]

    def wait_for(self, topic: str, predicate=lambda m: True, timeout: float = 5.0) -> mqtt.MQTTMessage:
        deadline = time.monotonic() + timeout
        with self._cond:
            seen = 0
            while True:
                msgs = self.messages[topic]
                for m in msgs[seen:]:
                    if predicate(m):
                        return m
                seen = len(msgs)
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise AssertionError(f"{timeout}s 안에 {topic} 조건 만족 메시지 없음")
                self._cond.wait(remaining)

    def wait_json(self, topic: str, predicate=lambda d: True, timeout: float = 5.0) -> dict:
        def pred(m):
            if not m.payload:
                return False
            try:
                return predicate(json.loads(m.payload))
            except ValueError:
                return False

        return json.loads(self.wait_for(topic, pred, timeout).payload)

    def send(self, topic: str, payload) -> None:
        if isinstance(payload, dict):
            payload = json.dumps(payload)
        self.client.publish(topic, payload, qos=1).wait_for_publish(3)

    def clear_retained(self, *topics: str) -> None:
        for t in topics:
            self.client.publish(t, b"", qos=1, retain=True).wait_for_publish(3)

    def close(self) -> None:
        self.client.disconnect()
        self.client.loop_stop()


@pytest.fixture
def machine_id():
    return f"test-{uuid.uuid4().hex[:8]}"


@pytest.fixture
def recorder(broker, machine_id):
    rec = Recorder(*broker)
    rec.subscribe(f"{Topics(machine_id).base}/#")
    yield rec
    t = Topics(machine_id)
    rec.clear_retained(t.state, t.online)
    rec.close()


@pytest.fixture
def simulator(broker, machine_id, recorder):
    """테스트 프로세스 안에서 시뮬레이터를 스레드로 실행 (빠른 가속, 20Hz)."""
    machine = CncMachine(MachineConfig(accel_rpm_per_s=6000))
    bridge = SimulatorBridge(machine, Topics(machine_id), *broker, telemetry_hz=20)
    th = threading.Thread(target=bridge.run, daemon=True)
    th.start()
    assert bridge.connected.wait(5), "시뮬레이터가 브로커에 연결하지 못함"
    recorder.wait_for(Topics(machine_id).online, lambda m: m.payload == b"online")
    yield bridge
    bridge.stop()
    th.join(5)
