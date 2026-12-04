class_name CncTwinLink
extends Node
## 가상 CNC 시뮬레이터의 MQTT 텔레메트리를 받아 실제 주축 RPM 을 제공합니다.
##
## 토픽 명세: docs/mqtt-topics.md (Python 시뮬레이터와 동일한 구조를 그대로 사용)
##   sim/cnc/{machineId}/telemetry  → "rpm" (실제 회전수) 사용. "targetRpm" 은 쓰지 않습니다.
##   sim/cnc/{machineId}/online     → "offline" 이면 즉시 데이터 무효 처리 (Last Will)
##
## 안전 규칙: is_live() 가 false 이면 (미연결, 데이터 끊김, 설비 offline)
## get_safe_rpm() 은 0 을 돌려주고, 스핀들은 0 으로 감속합니다.
##
## 실행 시 접속 정보 변경 (선택):
##   godot --path cnc-twin-3d -- --mqtt-host=127.0.0.1 --mqtt-port=1883 --machine-id=cnc-01

signal link_state_changed(state: LinkState)
## 유효한 텔레메트리를 받을 때마다 발생 (실제 rpm).
signal rpm_received(rpm: float)

enum LinkState {
	DISCONNECTED,     ## 브로커 미연결 (재연결 대기 중)
	CONNECTING,       ## 브로커 접속 시도 중
	WAITING_DATA,     ## 접속됨, 텔레메트리 아직 없음
	LIVE,             ## 텔레메트리 수신 중
	STALE,            ## 접속은 됐지만 텔레메트리가 stale_timeout_s 이상 끊김
	MACHINE_OFFLINE,  ## 시뮬레이터가 offline (정상 종료 또는 Last Will)
}

const TOPIC_PREFIX := "sim/cnc"
## Python 쪽과 같은 규칙 (simulator/cnc_sim/topics.py)
const MACHINE_ID_PATTERN := "^[A-Za-z0-9_\\-]{1,64}$"
## 이 범위를 벗어난 rpm 은 잘못된 데이터로 보고 버립니다 (시뮬레이터 최대 12000).
const MAX_VALID_RPM := 100000.0

@export var host := "127.0.0.1"
@export var port := 1883
@export var machine_id := "cnc-01"
@export var auto_connect := true

@export_group("Timing")
## 이 시간 동안 텔레메트리가 없으면 STALE (기본 10Hz → 약 10개 연속 누락)
@export var stale_timeout_s := 1.0
@export var keepalive_s := 10
@export var connect_timeout_s := 3.0
@export var reconnect_min_s := 1.0
@export var reconnect_max_s := 10.0

@export_group("Debug")
@export var verbose := false

var state: LinkState = LinkState.DISCONNECTED
## 마지막으로 받은 유효한 실제 rpm. is_live() 일 때만 의미가 있습니다.
var last_rpm := 0.0
## 마지막 텔레메트리 전체 (HUD 표시용)
var last_telemetry: Dictionary = {}
var last_error := ""

var _client := MqttClient.new()
var _last_data_ms := -1
var _reconnect_delay_s := 1.0
var _next_attempt_ms := 0
var _running := false


func _ready() -> void:
	_apply_cmdline_overrides()
	_client.connected.connect(_on_connected)
	_client.disconnected.connect(_on_disconnected)
	_client.message_received.connect(_on_message)
	if auto_connect:
		start()


func _exit_tree() -> void:
	stop()


## 접속을 시작하고 이후 자동 재연결합니다.
func start() -> void:
	if not RegEx.create_from_string(MACHINE_ID_PATTERN).search(machine_id):
		push_error("machine_id 형식 오류: %s (영문/숫자/_/- 1~64자)" % machine_id)
		return
	_client.keepalive_s = keepalive_s
	_client.connect_timeout_s = connect_timeout_s
	_client.subscribe(telemetry_topic())
	_client.subscribe(online_topic())
	_running = true
	_reconnect_delay_s = reconnect_min_s
	_next_attempt_ms = 0


func stop() -> void:
	_running = false
	_client.disconnect_from_host()
	_set_state(LinkState.DISCONNECTED)


func telemetry_topic() -> String:
	return "%s/%s/telemetry" % [TOPIC_PREFIX, machine_id]


func online_topic() -> String:
	return "%s/%s/online" % [TOPIC_PREFIX, machine_id]


func is_live() -> bool:
	return state == LinkState.LIVE


## 스핀들이 따라가야 할 실제 rpm. 데이터가 유효하지 않으면 0 (안전 정지).
func get_safe_rpm() -> float:
	return last_rpm if is_live() else 0.0


func state_name() -> String:
	return LinkState.keys()[state]


func _process(_delta: float) -> void:
	if not _running:
		return
	var now := Time.get_ticks_msec()
	if _client.get_state() == MqttClient.State.DISCONNECTED and now >= _next_attempt_ms:
		_attempt_connect()
	_client.poll()
	if state == LinkState.LIVE and now - _last_data_ms > int(stale_timeout_s * 1000.0):
		_warn("텔레메트리 %.1f초 이상 수신 없음 → 스핀들 안전 정지" % stale_timeout_s)
		_set_state(LinkState.STALE)


func _attempt_connect() -> void:
	_set_state(LinkState.CONNECTING)
	_log("브로커 접속 시도 %s:%d" % [host, port])
	var err := _client.connect_to_host(host, port)
	if err != OK:
		_on_disconnected("접속 시작 실패 (%s)" % error_string(err))


func _on_connected() -> void:
	_log("브로커 연결됨 %s:%d, 구독: %s" % [host, port, telemetry_topic()])
	last_error = ""
	_reconnect_delay_s = reconnect_min_s
	_set_state(LinkState.WAITING_DATA)


func _on_disconnected(reason: String) -> void:
	last_error = reason
	_warn("MQTT 연결 실패/끊김: %s → %.1f초 후 재연결" % [reason, _reconnect_delay_s])
	_next_attempt_ms = Time.get_ticks_msec() + int(_reconnect_delay_s * 1000.0)
	_reconnect_delay_s = minf(_reconnect_delay_s * 2.0, reconnect_max_s)
	_set_state(LinkState.DISCONNECTED)


func _on_message(topic: String, payload: PackedByteArray) -> void:
	if topic == telemetry_topic():
		var data := parse_telemetry(payload)
		if data.is_empty():
			_warn("잘못된 텔레메트리 무시: %s" % payload.get_string_from_utf8().left(120))
			return
		last_telemetry = data
		last_rpm = data["rpm"]
		_last_data_ms = Time.get_ticks_msec()
		_set_state(LinkState.LIVE)
		rpm_received.emit(last_rpm)
	elif topic == online_topic():
		var text := payload.get_string_from_utf8().strip_edges()
		if text == "offline":
			_warn("설비 offline → 스핀들 안전 정지")
			_set_state(LinkState.MACHINE_OFFLINE)
		elif text == "online" and state == LinkState.MACHINE_OFFLINE:
			_set_state(LinkState.WAITING_DATA)
		# 빈 페이로드 = retained 삭제(테스트 정리용) → 무시


## 텔레메트리 JSON 검증. 유효하면 Dictionary (rpm 은 float), 아니면 {}.
## rpm 은 실제 회전수이며 targetRpm 과 섞지 않습니다.
static func parse_telemetry(payload: PackedByteArray) -> Dictionary:
	# JSON.parse_string 은 실패 시 엔진 에러 로그를 남기므로 인스턴스 parse 사용
	var json := JSON.new()
	if json.parse(payload.get_string_from_utf8()) != OK:
		return {}
	var data: Variant = json.data
	if not (data is Dictionary):
		return {}
	var rpm: Variant = data.get("rpm")
	if typeof(rpm) != TYPE_FLOAT and typeof(rpm) != TYPE_INT:
		return {}
	var rpm_f := float(rpm)
	if is_nan(rpm_f) or rpm_f < 0.0 or rpm_f > MAX_VALID_RPM:
		return {}
	data["rpm"] = rpm_f
	return data


func _set_state(s: LinkState) -> void:
	if state == s:
		return
	state = s
	_log("상태: %s" % state_name())
	link_state_changed.emit(s)


func _apply_cmdline_overrides() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mqtt-host="):
			host = arg.get_slice("=", 1)
		elif arg.begins_with("--mqtt-port="):
			port = arg.get_slice("=", 1).to_int()
		elif arg.begins_with("--machine-id="):
			machine_id = arg.get_slice("=", 1)


func _log(msg: String) -> void:
	if verbose:
		print("[CncTwinLink] ", msg)


func _warn(msg: String) -> void:
	# 재연결이 반복될 때 콘솔이 넘치지 않도록 verbose 가 아니면 print 만 합니다.
	if verbose:
		push_warning("[CncTwinLink] " + msg)
	else:
		print("[CncTwinLink] ", msg)
