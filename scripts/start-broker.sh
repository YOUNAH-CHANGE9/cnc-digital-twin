#!/usr/bin/env bash
# 이 프로젝트 전용 Mosquitto 컨테이너(cnc-twin-mosquitto) 시작. 127.0.0.1 에만 바인딩.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
docker compose -f "$ROOT/compose.yaml" up -d --wait
docker compose -f "$ROOT/compose.yaml" ps
