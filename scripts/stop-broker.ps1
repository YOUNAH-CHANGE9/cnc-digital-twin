# 이 프로젝트의 Mosquitto 컨테이너만 중지/제거 (다른 컨테이너에는 영향 없음)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
docker compose -f (Join-Path $Root "compose.yaml") down
