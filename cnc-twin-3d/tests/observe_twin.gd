extends SceneTree
## 실제 씬(기본: 메인 씬 vmc_machine.tscn)을 헤드리스로 띄워 MQTT 연동 상태를 주기적으로 출력합니다.
## 브로커 + 시뮬레이터를 띄운 뒤 수동 확인/E2E 용도로 사용합니다.
##   godot --headless --path cnc-twin-3d --script res://tests/observe_twin.gd -- --seconds=20 [--scene=res://cnc_machine.tscn]
## 출력: t(s) | 링크 상태 | 수신 rpm | targetRpm | 보간 rpm | 화면 rpm | 스핀들 각도(deg)

var _scene: Node
var _elapsed := 0.0
var _next_print := 0.0
var _duration := 20.0


func _initialize() -> void:
	var scene_path: String = ProjectSettings.get_setting("application/run/main_scene")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seconds="):
			_duration = arg.get_slice("=", 1).to_float()
		elif arg.begins_with("--scene="):
			scene_path = arg.get_slice("=", 1)
	_scene = load(scene_path).instantiate()
	root.add_child(_scene)
	print("t\tlink\trpm\ttargetRpm\tsmoothed\tonscreen\tangle")


func _process(delta: float) -> bool:
	_elapsed += delta
	if _elapsed >= _next_print:
		_next_print += 0.25
		var link := _scene.find_child("MqttLink", true, false) as CncTwinLink
		var spindle := _scene.find_child("Spindle", true, false)
		print("%.2f\t%s\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f" % [
			_elapsed, link.state_name(), link.last_rpm,
			float(link.last_telemetry.get("targetRpm", -1.0)),
			spindle.display_rpm, spindle.visual_rpm, rad_to_deg(spindle.rotation.y)])
	return _elapsed >= _duration
