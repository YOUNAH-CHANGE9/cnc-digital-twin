# 최초 1회: Python 가상환경 + npm 의존성 설치, .env 생성 (Windows PowerShell)
# 실행: powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Invoke-Checked {
    param([string]$Exe, [string[]]$ArgList)
    & $Exe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "실패: $Exe $($ArgList -join ' ')" }
}

# Python 3.11+ 찾기: py 런처 우선
$Py = $null; $PyArgs = @()
foreach ($v in @("3.13", "3.12", "3.11")) {
    if (Get-Command py -ErrorAction SilentlyContinue) {
        & py "-$v" -c "import sys" 2>$null
        if ($LASTEXITCODE -eq 0) { $Py = "py"; $PyArgs = @("-$v"); break }
    }
}
if (-not $Py -and (Get-Command python -ErrorAction SilentlyContinue)) {
    & python -c "import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)"
    if ($LASTEXITCODE -eq 0) { $Py = "python" }
}
if (-not $Py) { throw "Python 3.11 이상이 필요합니다. https://www.python.org/downloads/ 에서 설치하세요." }
Write-Host "▶ Python: $Py $PyArgs"

$VenvPy = Join-Path $Root "simulator\.venv\Scripts\python.exe"
if (-not (Test-Path $VenvPy)) {
    Invoke-Checked $Py ($PyArgs + @("-m", "venv", (Join-Path $Root "simulator\.venv")))
}
Invoke-Checked $VenvPy @("-m", "pip", "install", "--quiet", "--upgrade", "pip")
Invoke-Checked $VenvPy @("-m", "pip", "install", "--quiet", "-e", "$Root\simulator[dev]")
Write-Host "▶ simulator\.venv 준비 완료"

Push-Location (Join-Path $Root "web-panel")
try { Invoke-Checked "npm" @("install", "--no-fund", "--no-audit") } finally { Pop-Location }
Write-Host "▶ web-panel 의존성 설치 완료"

$EnvFile = Join-Path $Root ".env"
if (-not (Test-Path $EnvFile)) {
    Copy-Item (Join-Path $Root ".env.example") $EnvFile
    Write-Host "▶ .env 생성"
}
Write-Host "완료. 다음: scripts\start-broker.ps1"
