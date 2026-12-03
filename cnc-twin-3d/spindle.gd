extends MeshInstance3D

@export var rpm: float = 300.0

func _process(delta: float) -> void:
	var degrees_per_second = rpm * 360.0 / 60.0
	rotate_y(deg_to_rad(degrees_per_second * delta))
