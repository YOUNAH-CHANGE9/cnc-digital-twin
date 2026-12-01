#!/usr/bin/env bash
# 이 프로젝트의 Mosquitto 컨테이너만 중지/제거 (다른 컨테이너에는 영향 없음)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
docker compose -f "$ROOT/compose.yaml" down
