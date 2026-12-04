# Godot 디지털 트윈 헤드리스 테스트 (브로커 불필요)
# Godot 실행 파일 경로: GODOT 환경 변수 (콘솔 버전 *_console.exe 권장)
#   $env:GODOT = "C:\Tools\Godot_v4.7.2-stable_win64_console.exe"; .\scripts\test-godot.ps1
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$Godot = if ($env:GODOT) { $env:GODOT } else { "godot" }
$Project = Join-Path $Root "cnc-twin-3d"

Write-Host "===== Godot (cnc-twin-3d) ====="
# 최초 1회 import 로 전역 클래스(MqttClient, CncTwinLink) 를 등록
& $Godot --headless --path $Project --import *> $null
& $Godot --headless --path $Project --script res://tests/run_tests.gd
if ($LASTEXITCODE -ne 0) { throw "Godot 테스트 실패" }
