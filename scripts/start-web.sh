#!/usr/bin/env bash
# React 웹 조작 보드 개발 서버 (http://127.0.0.1:5173)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/web-panel"
exec npm run dev
