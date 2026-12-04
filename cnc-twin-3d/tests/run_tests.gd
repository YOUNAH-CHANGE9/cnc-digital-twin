extends SceneTree
## Godot 헤드리스 테스트 (브로커 불필요).
##   godot --headless --path cnc-twin-3d --script res://tests/run_tests.gd
## 실패가 있으면 종료 코드 1.
##
## - MQTT 패킷 인코딩/파싱, 텔레메트리 검증, 스핀들 보간/화면 속도 계산
## - 루프백 가짜 브로커(TCPServer)로 실제 TCP 경로 검증:
##   CONNECT/SUBSCRIBE, 쪼개진 패킷, 한 번에 온 여러 패킷, QoS1 PUBACK,
##   데이터 끊김(STALE), offline, 연결 끊김 → 재연결, 접속 거부

const Spindle := preload("res://spindle.gd")

var _failures := 0
var _checks := 0
var _ran := false


## _initialize 시점에는 root 에 붙인 노드의 _ready 가 아직 호출되지 않으므로
## 첫 프레임에서 실행합니다.
func _process(_delta: float) -> bool:
	if _ran:
		return false
	_ran = true
	_run_all()
	return false


func _run_all() -> void:
	var tests := [
		"test_remaining_length",
		"test_encode_connect",
		"test_encode_subscribe",
		"test_parse_packet_partial_and_multiple",
		"test_parse_packet_malformed",
		"test_parse_publish",
		"test_parse_telemetry",
		"test_step_rpm",
		"test_visual_degrees",
		"test_client_loopback",
		"test_link_lifecycle",
		"test_link_connection_refused",
		"test_spindle_safe_stop",
		"test_vmc_scene_contracts",
		"test_vmc_spindle_geometry",
		"test_indicator_screen_text",
		"test_legacy_scene_loads",
	]
	for t in tests:
		var before := _failures
		call(t)
		print("%s %s" % ["PASS" if _failures == before else "FAIL", t])
	print("\n%d checks, %d failures" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("  ✗ ", msg)


func eq(actual: Variant, expected: Variant, msg: String) -> void:
	check(actual == expected, "%s: expected %s, got %s" % [msg, str(expected), str(actual)])


# ------------------------------------------------------------------ 패킷

func test_remaining_length() -> void:
	var cases := {
		0: [0x00], 127: [0x7F], 128: [0x80, 0x01], 16383: [0xFF, 0x7F],
		16384: [0x80, 0x80, 0x01], 2097151: [0xFF, 0xFF, 0x7F],
	}
	for n in cases:
		eq(MqttClient.encode_remaining_length(n), PackedByteArray(cases[n]), "remaining length %d" % n)
	# 인코딩 → 파싱 왕복
	for n in [0, 5, 127, 128, 300, 16384]:
		var body := PackedByteArray()
		body.resize(n)
		var pkt := PackedByteArray([0x30])
		pkt.append_array(MqttClient.encode_remaining_length(n))
		pkt.append_array(body)
		var p := MqttClient.parse_packet(pkt)
		eq(p.get("size"), pkt.size(), "roundtrip size %d" % n)
		eq((p.get("body") as PackedByteArray).size(), n, "roundtrip body %d" % n)


func test_encode_connect() -> void:
	var got := MqttClient.encode_connect("ab", 10)
	var expected := PackedByteArray([
		0x10, 14,
		0x00, 0x04, 0x4D, 0x51, 0x54, 0x54,  # "MQTT"
		0x04,  # 3.1.1
		0x02,  # clean session
		0x00, 0x0A,  # keepalive 10
		0x00, 0x02, 0x61, 0x62,  # client id "ab"
	])
	eq(got, expected, "CONNECT bytes")


func test_encode_subscribe() -> void:
	var got := MqttClient.encode_subscribe(1, "a/b", 0)
	eq(got, PackedByteArray([0x82, 8, 0x00, 0x01, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x00]), "SUBSCRIBE bytes")
	eq(MqttClient.encode_pingreq(), PackedByteArray([0xC0, 0x00]), "PINGREQ")
	eq(MqttClient.encode_puback(258), PackedByteArray([0x40, 0x02, 0x01, 0x02]), "PUBACK")


func test_parse_packet_partial_and_multiple() -> void:
	var a := _publish("t", '{"rpm":1}')
	var b := _publish("t", '{"rpm":2}')
	var both := a.duplicate()
	both.append_array(b)
	# 한 바이트씩 잘라도 완성 전에는 {} 를 돌려줘야 함
	for i in range(a.size()):
		check(MqttClient.parse_packet(a.slice(0, i)).is_empty(), "partial %d/%d" % [i, a.size()])
	var p1 := MqttClient.parse_packet(both)
	eq(p1.get("size"), a.size(), "first of two packets")
	var p2 := MqttClient.parse_packet(both.slice(p1["size"]))
	eq(p2.get("size"), b.size(), "second of two packets")


func test_parse_packet_malformed() -> void:
	check(MqttClient.parse_packet(PackedByteArray([0x30, 0xFF, 0xFF, 0xFF, 0xFF, 0x01])).has("error"),
		"5-byte remaining length rejected")
	check(MqttClient.parse_packet(PackedByteArray([0x30, 0xFF, 0xFF, 0xFF, 0x7F])).has("error"),
		"oversized packet rejected")


func test_parse_publish() -> void:
	var p := MqttClient.parse_packet(_publish("sim/cnc/cnc-01/telemetry", "hello"))
	var pub := MqttClient.parse_publish(p["flags"], p["body"])
	eq(pub.get("topic"), "sim/cnc/cnc-01/telemetry", "topic")
	eq((pub.get("payload") as PackedByteArray).get_string_from_utf8(), "hello", "payload")
	eq(pub.get("qos"), 0, "qos0")
	var q1 := MqttClient.parse_packet(_publish("t", "x", 1, 7, true))
	var pub1 := MqttClient.parse_publish(q1["flags"], q1["body"])
	eq(pub1.get("qos"), 1, "qos1")
	eq(pub1.get("packet_id"), 7, "packet id")
	eq(pub1.get("retain"), true, "retain")
	eq((pub1.get("payload") as PackedByteArray).get_string_from_utf8(), "x", "qos1 payload")
	check(MqttClient.parse_publish(0, PackedByteArray([0x00, 0x09, 0x61])).has("error"), "bad topic length")


# ------------------------------------------------------------------ 텔레메트리

func test_parse_telemetry() -> void:
	var ok := CncTwinLink.parse_telemetry(_bytes(
		'{"rpm":7421.5,"targetRpm":8000.0,"spindleLoad":38.2,"temperature":41.7,'
		+ '"vibration":1.82,"status":"RUNNING","ts":1764580000223}'))
	eq(ok.get("rpm"), 7421.5, "rpm (not targetRpm)")
	eq(ok.get("targetRpm"), 8000.0, "targetRpm kept separately")
	eq(CncTwinLink.parse_telemetry(_bytes('{"rpm":0,"status":"IDLE"}')).get("rpm"), 0.0, "int rpm 0")
	check(CncTwinLink.parse_telemetry(_bytes('{"targetRpm":8000}')).is_empty(), "missing rpm rejected (no fallback to targetRpm)")
	check(CncTwinLink.parse_telemetry(_bytes('{"rpm":"8000"}')).is_empty(), "string rpm rejected")
	check(CncTwinLink.parse_telemetry(_bytes('{"rpm":-5}')).is_empty(), "negative rpm rejected")
	check(CncTwinLink.parse_telemetry(_bytes('{"rpm":1e9}')).is_empty(), "absurd rpm rejected")
	check(CncTwinLink.parse_telemetry(_bytes('not json')).is_empty(), "invalid json rejected")
	check(CncTwinLink.parse_telemetry(_bytes('[1,2]')).is_empty(), "non-object rejected")
	check(CncTwinLink.parse_telemetry(PackedByteArray()).is_empty(), "empty payload rejected")


# ------------------------------------------------------------------ 스핀들 계산

func test_step_rpm() -> void:
	# 지수 평활로 목표에 수렴
	var r := 0.0
	for i in 120:  # 2초
		r = Spindle.step_rpm(r, 3000.0, 1.0 / 60.0, 0.15, 6000.0)
	eq(r, 3000.0, "converges to target")
	# 변화율 제한: 한 프레임에 max_rate*dt 이상 변하지 않음
	var one := Spindle.step_rpm(0.0, 12000.0, 0.1, 0.0, 6000.0)
	check(absf(one - 600.0) < 0.001, "rate limited step (got %f)" % one)
	# 안전 정지: 12000 → 0 을 3000 rpm/s 로 감속 → 약 4초
	r = 12000.0
	var t := 0.0
	while r > 0.0 and t < 10.0:
		r = Spindle.step_rpm(r, 0.0, 1.0 / 60.0, 0.0, 3000.0)  # spindle.gd 안전 정지와 동일 (tau=0)
		t += 1.0 / 60.0
	eq(r, 0.0, "fully stops at 0")
	check(t > 3.9 and t < 4.3, "safe stop takes ~4s (got %.2f)" % t)
	eq(Spindle.step_rpm(100.0, 0.0, 0.0, 0.15, 3000.0), 100.0, "dt=0 no change")


func test_visual_degrees() -> void:
	var dt := 1.0 / 60.0
	# 12000 rpm × 0.02 = 240 rpm → 4 rev/s → 24°/frame @60fps (< 180°: 스트로보 없음)
	check(absf(Spindle.visual_degrees_for_frame(12000.0, dt, 0.02, 30.0) - 24.0) < 0.001, "12000 rpm → 24°/frame")
	# 실제 속도 그대로라면 프레임당 1200° (3.3바퀴)
	check(absf(Spindle.visual_degrees_for_frame(12000.0, dt, 1.0, 9999.0) - 1200.0) < 0.001, "unscaled would be 1200°/frame")
	# 프레임 저하(10fps)에도 상한 유지
	eq(Spindle.visual_degrees_for_frame(12000.0, 0.1, 0.02, 30.0), 30.0, "clamped at low fps")
	eq(Spindle.visual_degrees_for_frame(0.0, dt, 0.02, 30.0), 0.0, "0 rpm no rotation")
	# 단조 증가: 빠를수록 빨리 돔 (상한 전까지)
	check(Spindle.visual_degrees_for_frame(8000.0, dt, 0.02, 30.0)
		< Spindle.visual_degrees_for_frame(12000.0, dt, 0.02, 30.0), "monotonic")


# ------------------------------------------------------------------ 루프백 (실제 TCP)

func test_client_loopback() -> void:
	var server := TCPServer.new()
	eq(server.listen(0, "127.0.0.1"), OK, "listen")
	var port := server.get_local_port()

	var client := MqttClient.new()
	client.client_id = "test-client"
	client.keepalive_s = 5
	client.subscribe("sim/cnc/t1/telemetry")
	var got: Array = []
	var conn_flag := [false]
	client.message_received.connect(func(topic, payload): got.append([topic, payload.get_string_from_utf8()]))
	client.connected.connect(func(): conn_flag[0] = true)
	eq(client.connect_to_host("127.0.0.1", port), OK, "connect_to_host")

	var peer: StreamPeerTCP = _accept(server, func(): client.poll())
	check(peer != null, "server accepted")
	if peer == null:
		return
	var inbox := PackedByteArray()
	var connect_pkt := _recv_packet(peer, inbox, func(): client.poll())
	eq(connect_pkt.get("type"), MqttClient.TYPE_CONNECT, "CONNECT received")

	# CONNACK 을 1바이트씩 나눠 보냄
	for byte in [0x20, 0x02, 0x00, 0x00]:
		peer.put_data(PackedByteArray([byte]))
		_pump(func(): client.poll(), 20)
	check(conn_flag[0], "connected signal after fragmented CONNACK")
	var sub := _recv_packet(peer, inbox, func(): client.poll())
	eq(sub.get("type"), MqttClient.TYPE_SUBSCRIBE, "SUBSCRIBE sent after CONNACK")

	# 두 PUBLISH 를 이어 붙인 뒤 엉뚱한 위치에서 잘라 두 번에 나눠 보냄
	var stream := _publish("sim/cnc/t1/telemetry", '{"rpm":100.0}')
	stream.append_array(_publish("sim/cnc/t1/telemetry", '{"rpm":200.0}', 1, 42))
	peer.put_data(stream.slice(0, 7))
	_pump(func(): client.poll(), 20)
	eq(got.size(), 0, "no message from partial data")
	peer.put_data(stream.slice(7))
	_wait(func(): return got.size() >= 2, func(): client.poll())
	eq(got.size(), 2, "two messages received")
	if got.size() == 2:
		eq(got[0][1], '{"rpm":100.0}', "first payload")
		eq(got[1][1], '{"rpm":200.0}', "second payload")
	var puback := _recv_packet(peer, inbox, func(): client.poll())
	eq(puback.get("type"), MqttClient.TYPE_PUBACK, "PUBACK for QoS1")

	client.disconnect_from_host()
	var disc := _recv_packet(peer, inbox, func(): pass)
	eq(disc.get("type"), MqttClient.TYPE_DISCONNECT, "DISCONNECT on close")
	server.stop()


func test_link_lifecycle() -> void:
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var link := CncTwinLink.new()
	link.auto_connect = false
	link.port = server.get_local_port()
	link.machine_id = "t2"
	link.stale_timeout_s = 0.3
	link.reconnect_min_s = 0.2
	root.add_child(link)
	link.start()
	var tick := func(): link._process(0.016)

	var peer := _broker_handshake(server, tick)
	check(peer != null, "link connected")
	if peer == null:
		link.queue_free()
		return
	_wait(func(): return link.state == CncTwinLink.LinkState.WAITING_DATA, tick)
	eq(link.state_name(), "WAITING_DATA", "waiting for data after connect")
	eq(link.get_safe_rpm(), 0.0, "no data → 0 rpm")

	peer.put_data(_publish("sim/cnc/t2/telemetry", '{"rpm":7421.5,"targetRpm":8000.0,"status":"STARTING"}'))
	_wait(func(): return link.is_live(), tick)
	eq(link.state_name(), "LIVE", "live after telemetry")
	eq(link.get_safe_rpm(), 7421.5, "uses rpm, not targetRpm")

	# 다른 설비 토픽은 무시
	peer.put_data(_publish("sim/cnc/other/telemetry", '{"rpm":1.0}'))
	_pump(tick, 30)
	eq(link.last_rpm, 7421.5, "other machine ignored")

	# 데이터 중단 → STALE → 0
	_wait(func(): return link.state == CncTwinLink.LinkState.STALE, tick, 2000)
	eq(link.state_name(), "STALE", "stale after timeout")
	eq(link.get_safe_rpm(), 0.0, "stale → 0 rpm")

	# 재수신 → LIVE, 이어서 offline (Last Will) → 0
	peer.put_data(_publish("sim/cnc/t2/telemetry", '{"rpm":5000}'))
	_wait(func(): return link.is_live(), tick)
	eq(link.get_safe_rpm(), 5000.0, "live again")
	peer.put_data(_publish("sim/cnc/t2/online", "offline", 0, 0, true))
	_wait(func(): return link.state == CncTwinLink.LinkState.MACHINE_OFFLINE, tick)
	eq(link.state_name(), "MACHINE_OFFLINE", "offline → machine offline")
	eq(link.get_safe_rpm(), 0.0, "offline → 0 rpm")

	# 브로커 연결 끊김 → DISCONNECTED → 자동 재연결 → 다시 LIVE
	peer.disconnect_from_host()
	_wait(func(): return link.state == CncTwinLink.LinkState.DISCONNECTED, tick)
	eq(link.state_name(), "DISCONNECTED", "disconnected detected")
	check(not link.last_error.is_empty(), "error reason recorded")
	var peer2 := _broker_handshake(server, tick, 3000)
	check(peer2 != null, "reconnected")
	if peer2 != null:
		peer2.put_data(_publish("sim/cnc/t2/telemetry", '{"rpm":1234}'))
		_wait(func(): return link.is_live(), tick)
		eq(link.get_safe_rpm(), 1234.0, "live after reconnect")
	link.stop()
	link.free()
	server.stop()


func test_link_connection_refused() -> void:
	# 잠깐 열었다 닫은 포트 = 아무도 듣지 않는 포트
	var tmp := TCPServer.new()
	tmp.listen(0, "127.0.0.1")
	var dead_port := tmp.get_local_port()
	tmp.stop()
	var link := CncTwinLink.new()
	link.auto_connect = false
	link.port = dead_port
	link.machine_id = "t3"
	link.connect_timeout_s = 1.0
	link.reconnect_min_s = 0.2
	root.add_child(link)
	link.start()
	var tick := func(): link._process(0.016)
	var saw_error := [false]
	link.link_state_changed.connect(func(s):
		if s == CncTwinLink.LinkState.DISCONNECTED: saw_error[0] = true)
	_wait(func(): return saw_error[0], tick, 4000)
	check(saw_error[0], "connection failure detected")
	eq(link.get_safe_rpm(), 0.0, "refused → 0 rpm")
	check(not link.last_error.is_empty(), "error recorded: " + link.last_error)
	link.stop()
	link.free()


func test_spindle_safe_stop() -> void:
	# 실제 노드로: LIVE 12000 → 연결 끊김 → 감속 정지
	var link := CncTwinLink.new()
	link.name = "Link"
	link.auto_connect = false
	var spindle := MeshInstance3D.new()
	spindle.set_script(Spindle)
	var parent := Node3D.new()
	parent.add_child(link)
	parent.add_child(spindle)
	spindle.link_path = NodePath("../Link")
	root.add_child(parent)

	link.state = CncTwinLink.LinkState.LIVE
	link.last_rpm = 12000.0
	for i in 600:
		spindle._process(1.0 / 60.0)
	check(absf(spindle.display_rpm - 12000.0) < 1.0, "spindle reaches 12000 (got %.1f)" % spindle.display_rpm)
	check(spindle.visual_rpm < 300.0, "on-screen speed scaled (got %.1f)" % spindle.visual_rpm)
	var angle_before: float = spindle.rotation.y
	spindle._process(1.0 / 60.0)
	check(not is_equal_approx(angle_before, spindle.rotation.y), "spindle rotates")

	link.state = CncTwinLink.LinkState.DISCONNECTED
	spindle._process(1.0 / 60.0)
	check(spindle.display_rpm > 11000.0, "decelerates gradually, no snap (got %.1f)" % spindle.display_rpm)
	for i in 300:
		spindle._process(1.0 / 60.0)
	eq(spindle.display_rpm, 0.0, "stopped after link loss")
	var still: float = spindle.rotation.y
	spindle._process(1.0 / 60.0)
	eq(spindle.rotation.y, still, "no rotation when stopped")
	parent.free()


# ------------------------------------------------------------------ 3D 씬 (vmc_machine.tscn)

const VMC_SCENE := "res://vmc_machine.tscn"
const LEGACY_SCENE := "res://cnc_machine.tscn"


## 씬을 인스턴스해 트리에 붙임 (MQTT 자동 접속은 끔)
func _spawn(path: String) -> Node:
	var packed := load(path) as PackedScene
	check(packed != null, "scene loads: " + path)
	if packed == null:
		return null
	var scene := packed.instantiate()
	var link := scene.find_child("MqttLink", true, false) as CncTwinLink
	if link != null:
		link.auto_connect = false
	root.add_child(scene)
	return scene


func test_vmc_scene_contracts() -> void:
	eq(ProjectSettings.get_setting("application/run/main_scene"), VMC_SCENE, "main scene is VMC")
	var scene := _spawn(VMC_SCENE)
	if scene == null:
		return
	var link := scene.find_child("MqttLink", true, false) as CncTwinLink
	check(link != null, "MqttLink is CncTwinLink")
	var spindle := scene.find_child("Spindle", true, false) as MeshInstance3D
	check(spindle != null and spindle.get_script() == Spindle, "Spindle uses spindle.gd")
	if link == null or spindle == null:
		scene.free()
		return
	check(spindle._link == link, "Spindle resolved MqttLink")
	var hud := scene.find_child("StatusLabel", true, false)
	check(hud != null and hud._link == link and hud._spindle == spindle, "HUD wired to link and spindle")
	var ind := scene.find_child("MachineIndicators", true, false)
	check(ind != null and ind._lamps.size() == 3 and ind._screen != null, "indicators: 3 lamps + pendant screen")
	eq(scene.find_children("*", "Camera3D", true, false).size(), 2, "two cameras")
	check(scene.find_child("WorldEnvironment", true, false) is WorldEnvironment, "environment present")
	for name in ["Enclosure", "DoorLeft", "DoorRight", "Column", "SpindleHead", "Table", "Vise",
			"Workpiece", "ToolChanger", "Pendant", "SignalTower", "ToolFlutes"]:
		check(scene.find_child(name, true, false) != null, "node exists: " + name)
	# 신호탑: 데이터 없으면 녹색 소등, RUNNING 이면 녹색 점등
	link.state = CncTwinLink.LinkState.LIVE
	link.last_telemetry = {"status": "RUNNING"}
	ind._process(0.2)
	check(ind._lamps["green"].emission_energy_multiplier > 0.0, "green lamp on when RUNNING")
	link.state = CncTwinLink.LinkState.DISCONNECTED
	ind._process(0.2)
	eq(ind._lamps["green"].emission_energy_multiplier, 0.0, "green lamp off without data")
	scene.free()


func test_vmc_spindle_geometry() -> void:
	var scene := _spawn(VMC_SCENE)
	if scene == null:
		return
	var link := scene.find_child("MqttLink", true, false) as CncTwinLink
	var spindle := scene.find_child("Spindle", true, false) as MeshInstance3D
	var tip := scene.find_child("ToolTip", true, false) as Node3D
	var work := scene.find_child("WorkpieceTop", true, false) as Node3D
	var marker := scene.find_child("RotationMarker", true, false) as Node3D
	check(tip != null and work != null and marker != null, "geometry markers exist")
	if tip == null or work == null or marker == null:
		scene.free()
		return
	var axis := spindle.global_position
	check(spindle.global_basis.y.normalized().dot(Vector3.UP) > 0.9999, "spindle axis vertical")
	check(Vector2(tip.global_position.x - axis.x, tip.global_position.z - axis.z).length() < 0.001,
		"tool tip on spindle axis")
	check(Vector2(work.global_position.x - axis.x, work.global_position.z - axis.z).length() < 0.01,
		"workpiece centered under spindle")
	var clearance := tip.global_position.y - work.global_position.y
	check(clearance > 0.02 and clearance < 0.3, "tool tip above workpiece (clearance %.3f m)" % clearance)
	check(tip.global_position.y < axis.y, "tool hangs below spindle")
	check(absf(axis.x) < 1.2 and absf(axis.z) < 1.05 and axis.y < 2.7, "spindle inside enclosure")

	# 회전 중에도 공구 끝은 축 위에 있고, 마커는 축을 중심으로 돈다
	link.state = CncTwinLink.LinkState.LIVE
	link.last_rpm = 8000.0
	var marker_before := marker.global_position
	var r_before := Vector2(marker_before.x - axis.x, marker_before.z - axis.z).length()
	for i in 90:
		spindle._process(1.0 / 60.0)
	var marker_after := marker.global_position
	check(marker_before.distance_to(marker_after) > 0.005, "rotation marker moves")
	check(absf(Vector2(marker_after.x - axis.x, marker_after.z - axis.z).length() - r_before) < 0.0005,
		"marker orbits the axis")
	check(Vector2(tip.global_position.x - axis.x, tip.global_position.z - axis.z).length() < 0.001,
		"tool tip stays on axis while spinning")
	check(absf(spindle.global_position.y - axis.y) < 1e-5, "spindle does not drift")
	scene.free()


func test_indicator_screen_text() -> void:
	var Indicators := load("res://machine_indicators.gd")
	var link := CncTwinLink.new()
	check(Indicators.screen_text(link).contains("NO DATA"), "screen shows NO DATA when not live")
	link.state = CncTwinLink.LinkState.LIVE
	link.last_rpm = 7421.5
	link.last_telemetry = {"status": "RUNNING", "targetRpm": 8000.0, "spindleLoad": 38.2, "temperature": 41.7}
	var text: String = Indicators.screen_text(link)
	check(text.contains("7422") and text.contains("8000") and text.contains("RUNNING"), "screen text: " + text)
	link.free()


func test_legacy_scene_loads() -> void:
	var scene := _spawn(LEGACY_SCENE)
	if scene == null:
		return
	var spindle := scene.find_child("Spindle", true, false)
	check(spindle != null and spindle._link != null, "legacy scene still wired to MqttLink")
	scene.free()


# ------------------------------------------------------------------ 헬퍼

func _bytes(s: String) -> PackedByteArray:
	return s.to_utf8_buffer()


func _publish(topic: String, payload: String, qos: int = 0, pid: int = 0, retain: bool = false) -> PackedByteArray:
	var body := MqttClient.encode_string(topic)
	if qos > 0:
		body.append_array(PackedByteArray([pid >> 8, pid & 0xFF]))
	body.append_array(payload.to_utf8_buffer())
	var first := 0x30 | (qos << 1) | (1 if retain else 0)
	var out := PackedByteArray([first])
	out.append_array(MqttClient.encode_remaining_length(body.size()))
	out.append_array(body)
	return out


func _pump(tick: Callable, iterations: int) -> void:
	for i in iterations:
		tick.call()
		OS.delay_msec(5)


func _wait(cond: Callable, tick: Callable, timeout_ms: int = 1500) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		tick.call()
		if cond.call():
			return true
		OS.delay_msec(5)
	return false


func _accept(server: TCPServer, tick: Callable, timeout_ms: int = 1500) -> StreamPeerTCP:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		tick.call()
		if server.is_connection_available():
			return server.take_connection()
		OS.delay_msec(5)
	return null


func _recv_packet(peer: StreamPeerTCP, inbox: PackedByteArray, tick: Callable) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline:
		tick.call()
		peer.poll()
		var n := peer.get_available_bytes()
		if n > 0:
			inbox.append_array(peer.get_partial_data(n)[1])
		var p := MqttClient.parse_packet(inbox)
		if not p.is_empty() and not p.has("error"):
			var rest := inbox.slice(p["size"])
			inbox.clear()
			inbox.append_array(rest)
			return p
		OS.delay_msec(5)
	return {}


## 가짜 브로커: 접속 수락 → CONNECT 확인 → CONNACK → SUBSCRIBE 확인 → SUBACK
func _broker_handshake(server: TCPServer, tick: Callable, timeout_ms: int = 1500) -> StreamPeerTCP:
	var peer := _accept(server, tick, timeout_ms)
	if peer == null:
		return null
	var inbox := PackedByteArray()
	if _recv_packet(peer, inbox, tick).get("type") != MqttClient.TYPE_CONNECT:
		return null
	peer.put_data(PackedByteArray([0x20, 0x02, 0x00, 0x00]))
	for i in 2:  # telemetry, online
		var sub := _recv_packet(peer, inbox, tick)
		if sub.get("type") != MqttClient.TYPE_SUBSCRIBE:
			return null
		var body: PackedByteArray = sub["body"]
		peer.put_data(PackedByteArray([0x90, 0x03, body[0], body[1], 0x00]))
	return peer
