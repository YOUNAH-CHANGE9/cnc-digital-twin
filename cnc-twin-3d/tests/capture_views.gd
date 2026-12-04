extends SceneTree
## 씬의 각 카메라 화면을 PNG 로 저장합니다 (렌더링이 필요하므로 --headless 없이 실행).
##   godot --path cnc-twin-3d --resolution 1600x900 --script res://tests/capture_views.gd -- --out=C:/tmp/shots
## 옵션: --scene=res://vmc_machine.tscn  --demo-rpm=8000 (브로커 없이 LIVE 상태를 흉내 내 회전/표시등 확인)

var _scene: Node
var _out := "user://captures"
var _demo_rpm := -1.0
var _frame := 0
var _cams: Array[Camera3D] = []
var _cam_index := 0


func _initialize() -> void:
	var scene_path: String = ProjectSettings.get_setting("application/run/main_scene")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out = arg.get_slice("=", 1)
		elif arg.begins_with("--scene="):
			scene_path = arg.get_slice("=", 1)
		elif arg.begins_with("--demo-rpm="):
			_demo_rpm = arg.get_slice("=", 1).to_float()
	DirAccess.make_dir_recursive_absolute(_out)
	_scene = load(scene_path).instantiate()
	var link := _scene.find_child("MqttLink", true, false) as CncTwinLink
	if link != null and _demo_rpm >= 0.0:
		link.auto_connect = false
	root.add_child(_scene)
	for n in _scene.find_children("*", "Camera3D", true, false):
		_cams.append(n)


func _process(_delta: float) -> bool:
	_frame += 1
	var link := _scene.find_child("MqttLink", true, false) as CncTwinLink
	if link != null and _demo_rpm >= 0.0:
		link.state = CncTwinLink.LinkState.LIVE
		link.last_rpm = _demo_rpm
		link.last_telemetry = {"rpm": _demo_rpm, "targetRpm": _demo_rpm, "status": "RUNNING",
			"spindleLoad": 38.2, "temperature": 41.7}
	if _cams.is_empty():
		return true
	# 카메라마다 90프레임 렌더 후 저장 (스핀들 가속, 그림자/SSAO 안정화)
	if _frame % 90 == 0:
		var img := root.get_texture().get_image()
		var path := "%s/%s.png" % [_out, _cams[_cam_index].name]
		img.save_png(path)
		print("saved ", path)
		_cam_index += 1
		if _cam_index >= _cams.size():
			return true
	if _frame % 90 == 1:
		_cams[_cam_index].make_current()
	return false
