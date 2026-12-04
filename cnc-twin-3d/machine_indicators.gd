extends Node
## 신호탑(적/황/녹)과 조작 패널 화면을 MQTT 링크/설비 상태에 맞춰 표시합니다.
## 표시 전용입니다. 스핀들 회전·안전 정지 로직(spindle.gd)과는 독립적입니다.
##
## 신호탑 규칙
##   녹색 점등 : 텔레메트리 수신 중 + RUNNING / STARTING
##   황색 점등 : 텔레메트리 수신 중 + IDLE / STOPPING
##   적색 점멸 : ALARM
##   황색 점멸 : 데이터 없음 (미연결, 수신 끊김, 설비 offline)

@export var link_path: NodePath
@export var red_lamp_path: NodePath
@export var amber_lamp_path: NodePath
@export var green_lamp_path: NodePath
@export var screen_label_path: NodePath
@export var lamp_on_energy := 4.0

var _link: CncTwinLink
var _lamps := {}  # "red"/"amber"/"green" -> StandardMaterial3D (인스턴스별 복제본)
var _lamp_colors := {}
var _screen: Label3D
var _t := 0.0
var _accum := 0.0


func _ready() -> void:
	_link = get_node_or_null(link_path) as CncTwinLink
	_screen = get_node_or_null(screen_label_path) as Label3D
	for key in ["red", "amber", "green"]:
		var lamp := get_node_or_null(get("%s_lamp_path" % key)) as GeometryInstance3D
		if lamp == null or not (lamp.material_override is StandardMaterial3D):
			continue
		# 씬을 여러 번 인스턴스해도 서로 영향이 없도록 머티리얼을 복제
		var mat := (lamp.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		lamp.material_override = mat
		_lamps[key] = mat
		_lamp_colors[key] = mat.albedo_color


func _process(delta: float) -> void:
	_t += delta
	_accum += delta
	if _accum < 0.1:
		return
	_accum = 0.0

	var live := _link != null and _link.is_live()
	var status := str(_link.last_telemetry.get("status", "")) if live else ""
	var blink := fmod(_t, 1.0) < 0.5
	_set_lamp("red", status == "ALARM" and blink)
	_set_lamp("green", status == "RUNNING" or status == "STARTING")
	_set_lamp("amber", (status == "IDLE" or status == "STOPPING") or (not live and blink))

	if _screen != null:
		_screen.text = screen_text(_link)


func _set_lamp(key: String, on: bool) -> void:
	var mat: StandardMaterial3D = _lamps.get(key)
	if mat == null:
		return
	mat.emission_energy_multiplier = lamp_on_energy if on else 0.0
	var base: Color = _lamp_colors[key]
	mat.albedo_color = base.lightened(0.5) if on else base


## 조작 패널 화면 문자열 (영문: 기본 폰트에 한글 글리프가 없을 수 있음)
static func screen_text(link: CncTwinLink) -> String:
	if link == null:
		return "NO LINK"
	if not link.is_live():
		return "%s\nNO DATA\nSPINDLE SAFE STOP" % link.machine_id.to_upper()
	var t := link.last_telemetry
	return "%s  %s\nS   %6.0f rpm\nCMD %6.0f rpm\nLOAD %5.1f %%  %5.1f C" % [
		link.machine_id.to_upper(), str(t.get("status", "?")),
		link.last_rpm, float(t.get("targetRpm", 0.0)),
		float(t.get("spindleLoad", 0.0)), float(t.get("temperature", 0.0))]
