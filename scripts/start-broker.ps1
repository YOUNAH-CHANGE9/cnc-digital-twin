# 이 프로젝트 전용 Mosquitto 컨테이너(cnc-twin-mosquitto) 시작. 127.0.0.1 에만 바인딩.
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
docker compose -f (Join-Path $Root "compose.yaml") up -d --wait
if ($LASTEXITCODE -ne 0) { throw "브로커 시작 실패 - Docker Desktop 이 실행 중인지 확인하세요" }
docker compose -f (Join-Path $Root "compose.yaml") ps
