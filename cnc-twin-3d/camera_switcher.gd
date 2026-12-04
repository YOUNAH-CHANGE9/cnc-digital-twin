extends Node
## [C] 키로 카메라를 순환합니다 (전체 보기 ↔ 스핀들 근접).

@export var cameras: Array[NodePath] = []
@export var toggle_key: Key = KEY_C

var _index := 0


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == toggle_key:
		next_camera()


func next_camera() -> void:
	if cameras.is_empty():
		return
	_index = (_index + 1) % cameras.size()
	var cam := get_node_or_null(cameras[_index]) as Camera3D
	if cam != null:
		cam.make_current()
