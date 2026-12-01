# 가상 CNC 시뮬레이터 실행. 추가 인자 예: --machine-id cnc-02 --accel 3000
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location (Join-Path $Root "simulator")
& ".\.venv\Scripts\python.exe" -m cnc_sim @args
