# CNC Digital Twin (MQTT 실습)

실제 설비 없이 **MQTT 로 가상 CNC 설비를 제어하고, 센서 데이터를 주고받고, 3D 로 상태를 동기화**하는 실습 프로젝트입니다.

> ⚠ 시뮬레이션 전용입니다. 실제 산업용 설비나 산업용 프로토콜(Modbus, OPC UA 등)과 연결하지 않습니다.
> 브로커는 인증 없는 로컬 개발용이며 `127.0.0.1` 에만 열립니다.

```
 [React 조작 보드] ──WebSocket :9001──┐
                                      ▼
 [Python 가상 CNC] ◀──TCP :1883──▶ [Mosquitto (Docker)] ◀──TCP :1883── [Godot 디지털 트윈]
```

| 폴더 | 내용 |
|---|---|
| `broker/`, `compose.yaml` | Docker Mosquitto 설정 (컨테이너 `cnc-twin-mosquitto`) |
| `simulator/` | Python 3.11+ 가상 CNC (`cnc_sim`) + 테스트 |
| `web-panel/` | React + Vite + TypeScript 조작 보드 |
| `cnc-twin-3d/` | Godot 4.7 3D 디지털 트윈 (MQTT 로 받은 실제 RPM 을 주축 회전에 반영) |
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

이어서 Godot 4.7 에서 `cnc-twin-3d/project.godot` 를 열고 **F5** (아래 [Godot 디지털 트윈](#godot-디지털-트윈) 참고).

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

## Godot 디지털 트윈

`cnc-twin-3d/` 는 TCP `127.0.0.1:1883` 으로 `sim/cnc/cnc-01/telemetry` 를 구독해, 텔레메트리의 **`rpm`(실제 회전수)** 을 스핀들 회전에 반영합니다. `targetRpm` 은 사용하지 않습니다. 애드온 없이 동봉된 GDScript MQTT 3.1.1 클라이언트(`cnc-twin-3d/mqtt/mqtt_client.gd`)를 씁니다.

**실행**: 브로커 → 시뮬레이터 실행 후 Godot 4.7 에서 `cnc-twin-3d/project.godot` 을 열고 F5. 웹 조작 보드나 `send_cmd` 로 `set_rpm` / `start` / `stop` 을 보내면 스핀들이 따라 가감속합니다. 왼쪽 위 HUD 에 연결 상태, 수신 rpm, 화면 회전 속도가 표시됩니다.

```bash
# 에디터 없이 실행 / 접속 정보 변경 (모두 선택)
godot --path cnc-twin-3d -- --mqtt-host=127.0.0.1 --mqtt-port=1883 --machine-id=cnc-01
# 헤드리스로 상태만 출력 (t, 링크 상태, 수신 rpm, targetRpm, 보간 rpm, 화면 rpm)
godot --headless --path cnc-twin-3d --script res://tests/observe_twin.gd -- --seconds=20
# 카메라별 스크린샷 저장 (창이 잠깐 뜸, --demo-rpm 은 브로커 없이 가동 상태를 흉내)
godot --path cnc-twin-3d --resolution 1600x900 --script res://tests/capture_views.gd -- --out=/tmp/shots --demo-rpm=8000
```

**씬**

| 씬 | 내용 |
|---|---|
| `vmc_machine.tscn` (메인) | 수직형 머시닝센터(VMC): 외장 가드·슬라이딩 도어(창), 베드·새들·테이블(T홈)·바이스·공작물, 컬럼·Z축·스핀들 헤드·모터, 공구 홀더·엔드밀, 우산형 ATC, 조작 패널(화면·E-stop), 신호탑, 작업등, 바닥 안전선. Godot 기본 메시(Box/Cylinder/Plane)만 사용 |
| `cnc_machine.tscn` (기존) | 단순 박스 모델. 그대로 보존되어 있고 같은 MQTT 기능으로 동작 |

**[C]** 키로 카메라 전환 (전체 보기 ↔ 스핀들 근접). 스핀들 축은 테이블 위 공작물 중심과 수직으로 일치하고, 공구 끝은 공작물 위 약 12cm 에 있습니다.

| 구성 | 파일 | 역할 |
|---|---|---|
| `MqttLink` 노드 | `cnc_twin_link.gd` | 접속·구독·재연결, 텔레메트리 검증, 끊김 감지 |
| `Spindle` 노드 (VMC: `Machine/Column/SpindleHead/Spindle`) | `spindle.gd` | 보간 가감속, 화면 회전 속도 변환, 안전 정지. 공구 홀더·엔드밀이 자식이라 함께 회전 |
| `HUD/StatusLabel` | `twin_hud.gd` | 상태 표시 |
| `MachineIndicators` (VMC) | `machine_indicators.gd` | 신호탑, 조작 패널 화면 (표시 전용) |
| `CameraSwitcher` (VMC) | `camera_switcher.gd` | [C] 카메라 전환 |

**신호탑**: 녹색 = RUNNING/STARTING, 황색 = IDLE/STOPPING, 적색 점멸 = ALARM, 황색 점멸 = 데이터 없음(미연결·끊김·offline).

설정은 에디터 인스펙터에서 바꿉니다 (`MqttLink`: host/port/machine_id/stale_timeout_s, `Spindle`: visual_scale 등).

**동작 규칙**

| 상황 | HUD 상태 | 스핀들 |
|---|---|---|
| 텔레메트리 수신 중 | `LIVE` | 수신 `rpm` 을 부드럽게 따라감 (시간 상수 0.15초) |
| 브로커 접속 전 / 첫 데이터 대기 | `CONNECTING` / `WAITING_DATA` | 정지 |
| 텔레메트리 1초 이상 끊김 | `STALE` | 3000 rpm/s 로 감속 정지 (12000 → 약 4초) |
| 시뮬레이터 종료·강제 종료 (`online`=`offline`, Last Will) | `MACHINE_OFFLINE` | 감속 정지 |
| 브로커 끊김 / 접속 실패 | `DISCONNECTED` | 감속 정지, 1→2→4…최대 10초 간격 자동 재연결 |

**화면 회전 속도**: 12000 rpm 을 그대로 그리면 60fps 에서 프레임당 3.3바퀴라 멈추거나 거꾸로 도는 것처럼 보입니다 (스트로보). 그래서 화면 속도 = 실제 rpm × `visual_scale`(기본 0.02, 12000 rpm → 240 rpm) 로 따로 계산하고, 프레임당 회전각을 30° 이하로 제한합니다. 회전 방향은 위에서 봤을 때 시계 방향(M03)입니다.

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
| Godot MQTT 클라이언트·연동·스핀들 (가짜 브로커 루프백 포함), 3D 씬 구성·축 정렬 | `cnc-twin-3d/tests/run_tests.gd` | ✗ |

Godot 테스트는 별도 스크립트로 실행합니다. Godot 실행 파일 경로를 `GODOT` 환경 변수로 지정하세요 (Windows 는 `*_console.exe`).

```bash
GODOT=/Applications/Godot.app/Contents/MacOS/Godot scripts/test-godot.sh
```
```powershell
$env:GODOT = "C:\...\Godot_v4.7.2-stable_win64_console.exe"; .\scripts\test-godot.ps1
```

브로커가 없으면 브로커가 필요한 테스트는 skip 됩니다. 테스트는 임의의 `test-xxxx` / `e2e-xxxx` 설비 ID 를 써서 실행 중인 `cnc-01` 과 섞이지 않습니다.

## 정리

```bash
scripts/stop-broker.sh   # 이 프로젝트 컨테이너만 제거 (다른 컨테이너 영향 없음)
```
