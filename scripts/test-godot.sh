#!/usr/bin/env bash
# Godot 디지털 트윈 헤드리스 테스트 (브로커 불필요)
# Godot 실행 파일 경로: GODOT 환경 변수 (기본값: godot)
#   GODOT=/Applications/Godot.app/Contents/MacOS/Godot scripts/test-godot.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"

echo "===== Godot (cnc-twin-3d) ====="
# 최초 1회 import 로 전역 클래스(MqttClient, CncTwinLink) 를 등록
"$GODOT" --headless --path "$ROOT/cnc-twin-3d" --import >/dev/null 2>&1 || true
"$GODOT" --headless --path "$ROOT/cnc-twin-3d" --script res://tests/run_tests.gd
