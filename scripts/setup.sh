#!/usr/bin/env bash
# 최초 1회: Python 가상환경 + npm 의존성 설치, .env 생성 (macOS / Linux)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  for c in python3.13 python3.12 python3.11 python3; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)'; then
      PY="$c"; break
    fi
  done
fi
if [ -z "$PY" ]; then
  echo "Python 3.11 이상이 필요합니다. (macOS: brew install python@3.11)" >&2
  exit 1
fi
echo "▶ Python: $($PY --version) ($PY)"

if [ ! -x "$ROOT/simulator/.venv/bin/python" ]; then
  "$PY" -m venv "$ROOT/simulator/.venv"
fi
"$ROOT/simulator/.venv/bin/python" -m pip install --quiet --upgrade pip
"$ROOT/simulator/.venv/bin/python" -m pip install --quiet -e "$ROOT/simulator[dev]"
echo "▶ simulator/.venv 준비 완료"

(cd "$ROOT/web-panel" && npm install --no-fund --no-audit)
echo "▶ web-panel 의존성 설치 완료"

if [ ! -f "$ROOT/.env" ]; then
  cp "$ROOT/.env.example" "$ROOT/.env"
  echo "▶ .env 생성"
fi
echo "완료. 다음: scripts/start-broker.sh"
