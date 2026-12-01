# CNC Digital Twin (MQTT 실습)

실제 설비 없이 **MQTT 로 가상 CNC 설비를 제어하고, 센서 데이터를 주고받고, 3D 로 상태를 동기화**하는 실습 프로젝트입니다.

> ⚠ 시뮬레이션 전용입니다. 실제 산업용 설비나 산업용 프로토콜(Modbus, OPC UA 등)과 연결하지 않습니다.
> 브로커는 인증 없는 로컬 개발용이며 `127.0.0.1` 에만 열립니다.

```
 [React 조작 보드] ──WebSocket :9001──┐
                                      ▼
 [Python 가상 CNC] ◀──TCP :1883──▶ [Mosquitto (Docker)] ◀──TCP :1883── [Unity 디지털 트윈]
```

| 폴더 | 내용 |
|---|---|
| `broker/`, `compose.yaml` | Docker Mosquitto 설정 (컨테이너 `cnc-twin-mosquitto`) |
| `simulator/` | Python 3.11+ 가상 CNC (`cnc_sim`) + 테스트 |
| `web-panel/` | React + Vite + TypeScript 조작 보드 |
| `unity/CncTwin/` | Unity 6 LTS 프로젝트 (다음 단계에서 생성) |
| `scripts/` | 실행 스크립트 (`.sh` = macOS, `.ps1` = Windows) |
| `docs/` | [MQTT 토픽 명세](docs/mqtt-topics.md), [Windows 설정](docs/setup-windows.md) |

## 빠른 시작 (macOS)

필요: Python 3.11+ (`brew install python@3.11`), Node.js 20+, Docker Desktop

```bash
scripts/setup.sh            # 최초 1회: venv, npm install, .env 생성
scripts/start-broker.sh     # 브로커 시작
scripts/start-simulator.sh  # 터미널 2: 가상 CNC
scripts/start-web.sh        # 터미널 3: http://127.0.0.1:5173
```

Windows 는 [docs/setup-windows.md](docs/setup-windows.md) 를 보세요.

## CLI 도구

```bash
cd simulator
.venv/bin/python -m cnc_sim.tools.monitor                # 토픽 실시간 보기 (--no-telemetry, --seconds 5)
.venv/bin/python -m cnc_sim.tools.send_cmd set_rpm 8000  # 명령 보내고 ack 확인
.venv/bin/python -m cnc_sim.tools.send_cmd start
.venv/bin/python -m cnc_sim.tools.send_cmd stop
.venv/bin/python -m cnc_sim.tools.send_cmd reset
```

시뮬레이터 옵션: `--machine-id`, `--telemetry-hz`, `--accel`, `--max-rpm`, `--thermal-tau`, `--alarm-temp` (`python -m cnc_sim --help`)

**알람 시연**: `--thermal-tau 5` 로 실행 → RPM 12000 가동 → 약 13초 후 과열 알람 (기본값 τ=30s 에서는 약 50초) → 정지·냉각 후 `reset`

## 테스트

```bash
scripts/test.sh
```

| 묶음 | 위치 | 브로커 필요 |
|---|---|---|
| 시뮬레이터 단위 테스트 (상태 머신, 물리 모델, 명령 파싱) | `simulator/tests/test_machine.py`, `test_commands.py` | ✗ |
| MQTT 통합 테스트 (왕복, retain, WebSocket, Last Will, CLI) | `simulator/tests/test_integration.py` | ✓ |
| 웹 프로토콜 단위 테스트 | `web-panel/src/mqtt/protocol.test.ts` | ✗ |
| 웹 E2E (mqtt.js/WebSocket ↔ 실제 Python 프로세스) | `web-panel/src/mqtt/e2e.test.ts` | ✓ |

브로커가 없으면 브로커가 필요한 테스트는 skip 됩니다. 테스트는 임의의 `test-xxxx` / `e2e-xxxx` 설비 ID 를 써서 실행 중인 `cnc-01` 과 섞이지 않습니다.

## 정리

```bash
scripts/stop-broker.sh   # 이 프로젝트 컨테이너만 제거 (다른 컨테이너 영향 없음)
```
