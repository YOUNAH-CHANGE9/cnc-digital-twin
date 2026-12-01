# React 웹 조작 보드 개발 서버 (http://127.0.0.1:5173)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location (Join-Path $Root "web-panel")
npm run dev
