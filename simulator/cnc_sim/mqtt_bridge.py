"""CncMachine 과 MQTT 브로커를 연결합니다.

- 명령(cmd)은 paho 네트워크 스레드에서 수신 → 큐 → 시뮬레이션 루프 스레드에서 처리
  (CncMachine 은 한 스레드에서만 접근하므로 락이 필요 없습니다)
- state: 변경 시에만 발행, retain
- telemetry: 주기 발행, QoS 0
- online: 접속 시 "online"(retain), 비정상 종료 시 브로커가 Last Will 로 "offline" 발행
"""

from __future__ import annotations

import json
import logging
import queue
import threading
import time
import uuid

import paho.mqtt.client as mqtt
from paho.mqtt.enums import CallbackAPIVersion

from .commands import CommandError, parse_command
from .machine import CncMachine
from .topics import OFFLINE, ONLINE, Topics

log = logging.getLogger(__name__)


def _dumps(obj: dict) -> str:
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"))


class SimulatorBridge:
    def __init__(
        self,
        machine: CncMachine,
        topics: Topics,
        host: str = "127.0.0.1",
        port: int = 1883,
        telemetry_hz: float = 10.0,
        keepalive: int = 10,
        client_id: str | None = None,
    ) -> None:
        if telemetry_hz <= 0:
            raise ValueError("telemetry_hz 는 0 보다 커야 합니다")
        self.machine = machine
        self.topics = topics
        self.host = host
        self.port = port
        self.period = 1.0 / telemetry_hz
        self.keepalive = keepalive

        self._commands: queue.Queue[bytes] = queue.Queue()
        self._stop = threading.Event()
        self.connected = threading.Event()
        self._force_state = True
        self._last_state_key: tuple | None = None

        self._client = mqtt.Client(
            CallbackAPIVersion.VERSION2,
            client_id=client_id or f"cnc-sim-{topics.machine_id}-{uuid.uuid4().hex[:6]}",
        )
        self._client.will_set(topics.online, OFFLINE, qos=1, retain=True)
        self._client.reconnect_delay_set(min_delay=1, max_delay=10)
        self._client.on_connect = self._on_connect
        self._client.on_disconnect = self._on_disconnect
        self._client.on_message = self._on_message

    # ------------------------------------------------------------- paho 콜백
    def _on_connect(self, client, userdata, flags, reason_code, properties) -> None:
        if reason_code.is_failure:
            log.error("브로커 연결 실패: %s", reason_code)
            return
        log.info("브로커 연결됨 %s:%s (machine=%s)", self.host, self.port, self.topics.machine_id)
        client.subscribe(self.topics.cmd, qos=1)
        client.publish(self.topics.online, ONLINE, qos=1, retain=True)
        self._force_state = True
        self.connected.set()

    def _on_disconnect(self, client, userdata, flags, reason_code, properties) -> None:
        self.connected.clear()
        if not self._stop.is_set():
            log.warning("브로커 연결 끊김 (%s) - 자동 재연결 시도", reason_code)

    def _on_message(self, client, userdata, msg) -> None:
        self._commands.put(msg.payload)

    # ------------------------------------------------------------- 실행 루프
    def run(self) -> None:
        """stop() 이 호출될 때까지 블로킹."""
        log.info("시뮬레이터 시작 - 브로커 %s:%s 접속 시도", self.host, self.port)
        self._client.connect_async(self.host, self.port, keepalive=self.keepalive)
        self._client.loop_start()
        try:
            last = time.monotonic()
            next_tick = last
            while not self._stop.is_set():
                self._drain_commands()
                now = time.monotonic()
                self.machine.step(now - last)
                last = now
                self._publish_state_if_changed()
                if self.connected.is_set():
                    self._client.publish(
                        self.topics.telemetry, _dumps(self.machine.telemetry()), qos=0
                    )
                next_tick += self.period
                delay = next_tick - time.monotonic()
                if delay < 0:  # 처리가 밀렸으면 기준 시각을 다시 잡음
                    next_tick = time.monotonic()
                    delay = 0
                self._stop.wait(delay)
        finally:
            self._shutdown()

    def stop(self) -> None:
        self._stop.set()

    def _shutdown(self) -> None:
        if self.connected.is_set():
            info = self._client.publish(self.topics.online, OFFLINE, qos=1, retain=True)
            try:
                info.wait_for_publish(timeout=2)
            except (RuntimeError, ValueError):
                pass
            self._client.disconnect()
        self._client.loop_stop()
        self.connected.clear()
        log.info("시뮬레이터 종료")

    # ------------------------------------------------------------- 처리
    def _drain_commands(self) -> None:
        while True:
            try:
                payload = self._commands.get_nowait()
            except queue.Empty:
                return
            self._handle_command(payload)

    def _handle_command(self, payload: bytes) -> None:
        try:
            cmd = parse_command(payload)
        except CommandError as exc:
            log.warning("잘못된 명령 거부: %s (%s)", exc.code, exc.message)
            self._publish_ack(exc.cmd_id, None, False, exc.code, exc.message)
            return

        result = self.machine.apply(cmd)
        log.info(
            "명령 %s%s -> %s",
            cmd.action.value,
            f"({cmd.value:g})" if cmd.value is not None else "",
            "OK" if result.ok else result.error,
        )
        self._publish_ack(cmd.id, cmd.action.value, result.ok, result.error, result.message)
        self._publish_state_if_changed()

    def _publish_ack(self, cmd_id, action, ok, error=None, message=None) -> None:
        ack: dict = {"id": cmd_id, "action": action, "ok": ok}
        if error:
            ack["error"] = error
        if message:
            ack["message"] = message
        ack["ts"] = int(time.time() * 1000)
        self._client.publish(self.topics.ack, _dumps(ack), qos=1)

    def _publish_state_if_changed(self) -> None:
        if not self.connected.is_set():
            return
        key = self.machine.state_key()
        if not self._force_state and key == self._last_state_key:
            return
        self._client.publish(self.topics.state, _dumps(self.machine.state()), qos=1, retain=True)
        self._last_state_key = key
        self._force_state = False
