#!/usr/bin/env bash
# 전체 테스트: Python 단위+통합, 웹 단위+E2E, 웹 빌드
# 통합/E2E 테스트는 브로커가 떠 있어야 실행됩니다 (없으면 skip).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "===== Python (simulator) ====="
(cd "$ROOT/simulator" && .venv/bin/python -m pytest -q)

echo "===== Web (web-panel) ====="
(cd "$ROOT/web-panel" && npm test && npm run build)
