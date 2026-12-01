"""MQTT 모니터: python -m cnc_sim.tools.monitor [--all] [--no-telemetry]

기본은 MACHINE_ID 설비의 토픽만, --all 이면 sim/cnc/# 전체를 출력합니다.
"""

from __future__ import annotations

import datetime as dt
import time

import paho.mqtt.client as mqtt
from paho.mqtt.enums import CallbackAPIVersion

from ..config import mqtt_arg_parser
from ..topics import PREFIX, Topics


def main(argv: list[str] | None = None) -> None:
    p = mqtt_arg_parser("CNC 시뮬레이터 MQTT 모니터")
    p.add_argument("--all", action="store_true", help="모든 설비 토픽 구독")
    p.add_argument("--no-telemetry", action="store_true", help="telemetry 숨기기")
    p.add_argument("--seconds", type=float, default=0, help="지정한 초 후 종료 (0=계속)")
    args = p.parse_args(argv)

    pattern = f"{PREFIX}/#" if args.all else f"{Topics(args.machine_id).base}/#"

    def on_connect(client, userdata, flags, reason_code, properties):
        print(f"[monitor] {args.host}:{args.port} 연결됨 → 구독 {pattern}")
        client.subscribe(pattern, qos=1)

    def on_message(client, userdata, msg):
        if args.no_telemetry and msg.topic.endswith("/telemetry"):
            return
        ts = dt.datetime.now().strftime("%H:%M:%S.%f")[:-3]
        retained = " (retained)" if msg.retain else ""
        print(f"{ts} {msg.topic}{retained} {msg.payload.decode('utf-8', 'replace')}", flush=True)

    client = mqtt.Client(CallbackAPIVersion.VERSION2)
    client.on_connect = on_connect
    client.on_message = on_message
    client.connect(args.host, args.port, keepalive=30)
    try:
        if args.seconds > 0:
            client.loop_start()
            time.sleep(args.seconds)
            client.loop_stop()
        else:
            client.loop_forever()
    except KeyboardInterrupt:
        pass
    finally:
        client.disconnect()


if __name__ == "__main__":
    main()
