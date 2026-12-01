# Windows 설정 (LG 그램 등)

## 1. 필요한 프로그램

| 프로그램 | 버전 | 비고 |
|---|---|---|
| Git for Windows | 최신 | |
| Python | 3.11 이상 | 설치 시 **py launcher** 포함 (기본값) |
| Node.js | 20 LTS 이상 | npm 포함 |
| Docker Desktop | 최신 | WSL 2 백엔드 |
| Unity Hub + Unity 6 LTS | 맥과 같은 버전 | Unity 단계에서 설치 |

## 2. 최초 설정

PowerShell 에서:

```powershell
git clone <저장소 주소> cnc-digital-twin
cd cnc-digital-twin
powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
```

`-ExecutionPolicy Bypass` 는 이 명령 한 번에만 적용됩니다. 시스템 실행 정책은 바꾸지 않습니다.

## 3. 실행 (터미널 3개)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\start-broker.ps1      # 1. 브로커 (Docker Desktop 먼저 실행)
powershell -ExecutionPolicy Bypass -File scripts\start-simulator.ps1   # 2. 시뮬레이터
powershell -ExecutionPolicy Bypass -File scripts\start-web.ps1         # 3. 웹 보드 → http://127.0.0.1:5173
```

테스트: `powershell -ExecutionPolicy Bypass -File scripts\test.ps1`

## 4. 주의사항

- **포트 충돌**: 다른 Mosquitto(예: 다른 프로젝트 컨테이너, Windows 서비스로 설치된 Mosquitto)가 1883/9001 을 쓰고 있으면 시작에 실패합니다. 그 프로그램을 잠시 멈추거나, 이 프로젝트 브로커를 먼저 내리세요.
- **줄바꿈**: `.gitattributes` 가 맞춰 주므로 `git config core.autocrlf` 를 바꿀 필요가 없습니다.
- **외부 노출 없음**: 브로커와 웹 서버 모두 `127.0.0.1` 에만 열리므로 Windows 방화벽 설정이 필요 없습니다. 맥과 Windows 는 각자 자기 PC 의 브로커를 씁니다.
- `python` 명령이 Microsoft Store 로 연결되면, setup.ps1 은 `py -3.11` 을 우선 사용하므로 그대로 진행하면 됩니다.
