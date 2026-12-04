extends Label
## 연결 상태와 RPM 을 화면 왼쪽 위에 표시합니다 (검증용).
## 실제 RPM(수신값)과 화면 회전 속도가 다르다는 것을 함께 보여 줍니다.

@export var link_path: NodePath
@export var spindle_path: NodePath

const STATE_COLORS := {
	"LIVE": Color(0.45, 0.95, 0.5),
	"WAITING_DATA": Color(1.0, 0.85, 0.3),
	"CONNECTING": Color(1.0, 0.85, 0.3),
}

var _link: CncTwinLink
var _spindle: Node
var _accum := 0.0


func _ready() -> void:
	_link = get_node_or_null(link_path) as CncTwinLink
	_spindle = get_node_or_null(spindle_path)


func _process(delta: float) -> void:
	_accum += delta
	if _accum < 0.1:
		return
	_accum = 0.0

	var lines: PackedStringArray = []
	if _link == null:
		lines.append("MQTT: (no link, manual mode)")
	else:
		var st := _link.state_name()
		lines.append("MQTT %s:%d  %s  [%s]" % [_link.host, _link.port, _link.telemetry_topic(), st])
		if not _link.last_error.is_empty() and not _link.is_live():
			lines.append("  last error: %s" % _link.last_error)
		var t := _link.last_telemetry
		if _link.is_live():
			lines.append("Machine: %s   rpm %.0f   target %.0f" % [
				t.get("status", "?"), _link.last_rpm, float(t.get("targetRpm", 0.0))])
		else:
			lines.append("Machine: no live data -> spindle safe stop")
		add_theme_color_override("font_color", STATE_COLORS.get(st, Color(1.0, 0.45, 0.4)))
	if _spindle != null:
		lines.append("Spindle: smoothed %.0f rpm   on-screen %.0f rpm (visual x%.3f)" % [
			_spindle.display_rpm, _spindle.visual_rpm, _spindle.visual_scale])
	text = "\n".join(lines)
