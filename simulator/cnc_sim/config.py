"""환경 변수(.env) + 명령행 인자 설정."""

from __future__ import annotations

import argparse
import os

from dotenv import find_dotenv, load_dotenv


def load_env() -> None:
    """현재 폴더에서 위로 올라가며 .env 를 찾아 로드 (이미 설정된 환경 변수는 유지)."""
    path = find_dotenv(usecwd=True)
    if path:
        load_dotenv(path, override=False)


def mqtt_arg_parser(description: str) -> argparse.ArgumentParser:
    load_env()
    p = argparse.ArgumentParser(description=description)
    p.add_argument("--host", default=os.getenv("MQTT_HOST", "127.0.0.1"))
    p.add_argument("--port", type=int, default=int(os.getenv("MQTT_PORT", "1883")))
    p.add_argument("--machine-id", default=os.getenv("MACHINE_ID", "cnc-01"))
    return p
