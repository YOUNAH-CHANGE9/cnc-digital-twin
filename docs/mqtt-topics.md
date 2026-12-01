# MQTT 토픽 / 페이로드 명세

기본 경로: `sim/cnc/{machineId}/...` (기본 machineId `cnc-01`)
`sim/` 접두어는 시뮬레이션 데이터임을 뜻합니다. machineId 는 영문/숫자/`_`/`-` 1~64자.

| 토픽 | 방향 | QoS | Retain | 설명 |
|---|---|---|---|---|
| `sim/cnc/{id}/cmd` | 조작 보드 → 설비 | 1 | ✗ | 제어 명령 |
| `sim/cnc/{id}/ack` | 설비 → 조작 보드 | 1 | ✗ | 명령 처리 결과 |
| `sim/cnc/{id}/state` | 설비 → 전체 | 1 | ✓ | 상태가 바뀔 때만 발행 |
| `sim/cnc/{id}/telemetry` | 설비 → 전체 | 0 | ✗ | 센서 데이터, 기본 10Hz |
| `sim/cnc/{id}/online` | 설비 → 전체 | 1 | ✓ | `online` / `offline` (Last Will) |

브로커: TCP `127.0.0.1:1883` (Python, Unity), WebSocket `ws://127.0.0.1:9001` (브라우저)

## cmd

```json
{ "id": "a1b2", "action": "start" }
{ "id": "a1b3", "action": "stop" }
{ "id": "a1b4", "action": "set_rpm", "value": 8000 }
{ "id": "a1b5", "action": "reset" }
```

- `id`: 선택, 문자열(최대 64자). ack 에 그대로 돌아옵니다.
- `value`: `set_rpm` 에만 필요. 0 ~ 12000.

| action | 동작 |
|---|---|
| `start` | IDLE/STOPPING → STARTING. 이미 가동 중이면 그대로 성공. ALARM 에서는 거부 |
| `stop` | STARTING/RUNNING → STOPPING. 이미 정지(중)면 그대로 성공 |
| `set_rpm` | 목표 RPM 변경. 정지 상태에서도 저장해 두었다가 다음 가동에 사용. 가동 중 0 → STOPPING |
| `reset` | ALARM 해제 → IDLE. 주축 정지 + 온도 75℃ 미만일 때만 가능 |

## ack

```json
{ "id": "a1b4", "action": "set_rpm", "ok": true, "ts": 1764580000123 }
{ "id": "a1b9", "action": "set_rpm", "ok": false, "error": "RPM_OUT_OF_RANGE", "message": "RPM 은 0 ~ 12000 범위여야 합니다", "ts": 1764580000456 }
```

| error | 의미 |
|---|---|
| `INVALID_JSON` | JSON 이 아님 (`id`, `action` 은 null) |
| `INVALID_PAYLOAD` | JSON 객체가 아니거나 id 형식 오류 |
| `UNKNOWN_ACTION` | 알 수 없는 action |
| `INVALID_VALUE` | set_rpm 의 value 가 숫자가 아님 |
| `RPM_OUT_OF_RANGE` | 0 ~ 12000 범위 밖 |
| `ALARM_ACTIVE` | 알람 중 가동 시도 |
| `TARGET_RPM_ZERO` | 목표 RPM 0 인 상태에서 가동 시도 |
| `RPM_NOT_ZERO` | 주축이 도는 중 reset 시도 |
| `TEMPERATURE_HIGH` | 냉각 전 reset 시도 |

## state (retained)

```json
{ "status": "RUNNING", "targetRpm": 8000.0, "alarm": null, "ts": 1764580000123 }
```

- `status`: `IDLE` | `STARTING` | `RUNNING` | `STOPPING` | `ALARM`
- `alarm`: `null` | `"OVER_TEMPERATURE"`

```
IDLE --start--> STARTING --(목표 RPM 도달)--> RUNNING
STARTING/RUNNING --stop--> STOPPING --(0 rpm)--> IDLE
(모든 상태) --온도 ≥ 80℃--> ALARM (비상 감속 4000 rpm/s) --reset--> IDLE
```

RUNNING 중 목표 RPM 을 바꾸면 상태는 RUNNING 을 유지하고 `rpm` 이 `targetRpm` 으로 가감속합니다.

## telemetry

```json
{ "rpm": 7421.5, "targetRpm": 8000.0, "spindleLoad": 38.2,
  "temperature": 41.7, "vibration": 1.82, "status": "RUNNING", "ts": 1764580000223 }
```

| 필드 | 단위 | 모델 |
|---|---|---|
| `rpm` | rpm | 목표값으로 1500 rpm/s 가감속 |
| `spindleLoad` | % | 5 + 35·(rpm/max) + 가감속 중 최대 +20, 노이즈 |
| `temperature` | ℃ | 1차 지연(τ=30s), 평형 = 25 + 70·(rpm/max)² → 최고속 장시간이면 알람 |
| `vibration` | mm/s | 0.1 + 2.4·(rpm/max)^1.5 + 가감속 성분 + 60℃ 이상 시 증가, 노이즈 |
| `ts` | ms | Unix epoch |

## online (retained)

- 시뮬레이터 접속 시 `online`
- 정상 종료 시 `offline`
- 비정상 종료(강제 종료, 네트워크 단절) 시 브로커가 Last Will 로 `offline` 발행
- 빈 페이로드는 retained 메시지 삭제(테스트 정리용)이므로 무시합니다
