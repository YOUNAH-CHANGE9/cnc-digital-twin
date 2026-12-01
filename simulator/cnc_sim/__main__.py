"""실행: python -m cnc_sim [--host 127.0.0.1] [--machine-id cnc-01] ..."""

from __future__ import annotations

import logging
import os
import signal

from .config import mqtt_arg_parser
from .machine import CncMachine, MachineConfig
from .mqtt_bridge import SimulatorBridge
from .topics import Topics


def main(argv: list[str] | None = None) -> None:
    defaults = MachineConfig()
    p = mqtt_arg_parser("가상 CNC 설비 시뮬레이터 (시뮬레이션 전용)")
    p.add_argument("--telemetry-hz", type=float, default=float(os.getenv("TELEMETRY_HZ", "10")))
    p.add_argument("--accel", type=float, default=defaults.accel_rpm_per_s, help="가감속 rpm/s")
    p.add_argument("--max-rpm", type=float, default=defaults.max_rpm)
    p.add_argument("--thermal-tau", type=float, default=defaults.thermal_tau_s, help="열 시정수(초)")
    p.add_argument("--alarm-temp", type=float, default=defaults.alarm_temp_c)
    p.add_argument("--log-level", default="INFO")
    args = p.parse_args(argv)

    logging.basicConfig(
        level=args.log_level.upper(),
        format="%(asctime)s %(levelname)-7s %(name)s: %(message)s",
    )

    machine = CncMachine(
        MachineConfig(
            max_rpm=args.max_rpm,
            accel_rpm_per_s=args.accel,
            thermal_tau_s=args.thermal_tau,
            alarm_temp_c=args.alarm_temp,
        )
    )
    bridge = SimulatorBridge(
        machine,
        Topics(args.machine_id),
        host=args.host,
        port=args.port,
        telemetry_hz=args.telemetry_hz,
    )

    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, lambda *_: bridge.stop())
    try:
        bridge.run()
    except KeyboardInterrupt:
        bridge.stop()


if __name__ == "__main__":
    main()
