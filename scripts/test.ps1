# 전체 테스트: Python 단위+통합, 웹 단위+E2E, 웹 빌드
# 통합/E2E 테스트는 브로커가 떠 있어야 실행됩니다 (없으면 skip).
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

Write-Host "===== Python (simulator) ====="
Push-Location (Join-Path $Root "simulator")
try {
    & ".\.venv\Scripts\python.exe" -m pytest -q
    if ($LASTEXITCODE -ne 0) { throw "Python 테스트 실패" }
} finally { Pop-Location }

Write-Host "===== Web (web-panel) ====="
Push-Location (Join-Path $Root "web-panel")
try {
    npm test
    if ($LASTEXITCODE -ne 0) { throw "웹 테스트 실패" }
    npm run build
    if ($LASTEXITCODE -ne 0) { throw "웹 빌드 실패" }
} finally { Pop-Location }
