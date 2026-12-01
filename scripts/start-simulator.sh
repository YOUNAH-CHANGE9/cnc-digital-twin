#!/usr/bin/env bash
# 가상 CNC 시뮬레이터 실행. 추가 인자 예: --machine-id cnc-02 --accel 3000
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/simulator"
exec .venv/bin/python -m cnc_sim "$@"
