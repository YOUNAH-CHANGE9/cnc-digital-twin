extends MeshInstance3D
## CNC 주축 회전 표시.
##
## 세 가지 값을 구분합니다.
##   1) 실제 RPM (source)   : MQTT 텔레메트리 "rpm" (CncTwinLink.get_safe_rpm())
##   2) 보간 RPM (display_rpm): 10Hz 로 띄엄띄엄 오는 값을 부드럽게 따라가는 값
##   3) 화면 회전 (visual_rpm) : 보간 RPM × visual_scale. 12000 rpm 을 그대로 그리면
##      60fps 에서 프레임당 3.3바퀴라 멈추거나 거꾸로 도는 것처럼 보이므로(스트로보)
##      화면용 속도를 따로 두고, 프레임당 회전각에도 상한을 둡니다.
##
## 링크가 LIVE 가 아니면 (연결 끊김, 데이터 중단, 설비 offline) 목표를 0 으로 두고
## safe_stop_decel_rpm_per_s 로 감속해 정지합니다.

## CncTwinLink 노드. 비워 두면 manual_rpm 으로 돕니다 (MQTT 없이 미리보기).
@export var link_path: NodePath
@export var manual_rpm := 300.0

@export_group("Smoothing")
## 수신값을 따라가는 시간 상수(초). 클수록 부드럽지만 늦게 반응합니다.
@export var smoothing_time_s := 0.15
## 정상 수신 중 보간 RPM 의 최대 변화율 (시뮬레이터 가감속 1500 rpm/s 보다 충분히 크게)
@export var max_rate_rpm_per_s := 6000.0
## 데이터가 끊겼을 때 정지까지의 감속률 (12000 rpm → 약 4초)
@export var safe_stop_decel_rpm_per_s := 3000.0

@export_group("Visual")
## 화면 회전 속도 = 보간 RPM × visual_scale (12000 rpm → 240 rpm 으로 표시)
@export var visual_scale := 0.02
## 프레임당 최대 회전각(도). 프레임이 떨어져도 스트로보가 생기지 않게 제한합니다.
@export_range(1.0, 90.0) var max_visual_deg_per_frame := 30.0
## 위에서 봤을 때 시계 방향 (M03 정회전)
@export var clockwise := true

## 보간된 실제 RPM (HUD 표시용)
var display_rpm := 0.0
## 화면에서 실제로 그리는 회전 속도 (rpm)
var visual_rpm := 0.0

var _link: CncTwinLink = null
var _angle := 0.0


func _ready() -> void:
	if not link_path.is_empty():
		_link = get_node_or_null(link_path) as CncTwinLink
		if _link == null:
			push_warning("Spindle: link_path 가 CncTwinLink 가 아닙니다 → 정지 상태 유지")
	_angle = rotation.y


func _process(delta: float) -> void:
	var target := source_rpm()
	if is_source_live():
		display_rpm = step_rpm(display_rpm, target, delta, smoothing_time_s, max_rate_rpm_per_s)
	else:
		# 안전 정지: 평활 없이 일정 감속률로 직선 감속 (정지 시간 예측 가능)
		display_rpm = step_rpm(display_rpm, 0.0, delta, 0.0, safe_stop_decel_rpm_per_s)

	var deg := visual_degrees_for_frame(display_rpm, delta, visual_scale, max_visual_deg_per_frame)
	visual_rpm = deg / (6.0 * delta) if delta > 0.0 else 0.0
	var direction := -1.0 if clockwise else 1.0
	_angle = wrapf(_angle + direction * deg_to_rad(deg), 0.0, TAU)
	rotation.y = _angle


## 따라가야 할 실제 RPM. 링크가 유효하지 않으면 0.
func source_rpm() -> float:
	if link_path.is_empty():
		return manual_rpm
	if _link == null:
		return 0.0  # 설정 오류 시에도 안전하게 정지
	return _link.get_safe_rpm()


func is_source_live() -> bool:
	if link_path.is_empty():
		return true
	return _link != null and _link.is_live()


## current → target 을 지수 평활로 따라가되, 변화율은 max_rate 로 제한합니다.
static func step_rpm(current: float, target: float, dt: float, tau: float, max_rate: float) -> float:
	if dt <= 0.0:
		return current
	var next := target
	if tau > 0.0:
		next = current + (target - current) * (1.0 - exp(-dt / tau))
	var max_step := max_rate * dt
	next = clampf(next, current - max_step, current + max_step)
	if absf(next - target) < 0.5:
		next = target  # 지수 평활의 꼬리 제거 (0 rpm 에서 완전히 정지)
	return maxf(next, 0.0)


## 이번 프레임에 화면에서 돌릴 각도(도). rpm × 360/60 = rpm × 6 deg/s.
static func visual_degrees_for_frame(rpm: float, dt: float, ratio: float, max_deg_per_frame: float) -> float:
	if dt <= 0.0 or rpm <= 0.0:
		return 0.0
	return minf(rpm * ratio * 6.0 * dt, max_deg_per_frame)
