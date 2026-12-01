"""명령 전송: python -m cnc_sim.tools.send_cmd start | stop | reset | set_rpm 8000

ack 를 기다렸다가 결과를 출력합니다. 성공 시 종료 코드 0, 실패/타임아웃 시 1.
"""

from __future__ import annotations

import json
import sys
import threading
import uuid

import paho.mqtt.client as mqtt
from paho.mqtt.enums import CallbackAPIVersion

from ..config import mqtt_arg_parser
from ..topics import Topics


def main(argv: list[str] | None = None) -> int:
    p = mqtt_arg_parser("가상 CNC 설비 명령 전송")
    p.add_argument("action", choices=["start", "stop", "reset", "set_rpm"])
    p.add_argument("value", nargs="?", type=float, help="set_rpm 의 목표 RPM")
    p.add_argument("--timeout", type=float, default=3.0)
    args = p.parse_args(argv)
    if args.action == "set_rpm" and args.value is None:
        p.error("set_rpm 은 RPM 값이 필요합니다. 예: set_rpm 8000")

    topics = Topics(args.machine_id)
    cmd_id = uuid.uuid4().hex[:8]
    cmd: dict = {"id": cmd_id, "action": args.action}
    if args.action == "set_rpm":
        cmd["value"] = args.value

    done = threading.Event()
    result: dict = {}

    def on_connect(client, userdata, flags, reason_code, properties):
        client.subscribe(topics.ack, qos=1)

    def on_subscribe(client, userdata, mid, reason_codes, properties):
        client.publish(topics.cmd, json.dumps(cmd), qos=1)
        print(f"→ {topics.cmd} {json.dumps(cmd)}")

    def on_message(client, userdata, msg):
        try:
            ack = json.loads(msg.payload)
        except json.JSONDecodeError:
            return
        if ack.get("id") == cmd_id:
            result.update(ack)
            done.set()

    client = mqtt.Client(CallbackAPIVersion.VERSION2)
    client.on_connect = on_connect
    client.on_subscribe = on_subscribe
    client.on_message = on_message
    client.connect(args.host, args.port, keepalive=30)
    client.loop_start()
    try:
        if not done.wait(args.timeout):
            print("✗ ack 타임아웃 - 시뮬레이터가 실행 중인지 확인하세요")
            return 1
        print(f"← {topics.ack} {json.dumps(result, ensure_ascii=False)}")
        return 0 if result.get("ok") else 1
    finally:
        client.disconnect()
        client.loop_stop()


if __name__ == "__main__":
    sys.exit(main())
