class_name MqttClient
extends RefCounted
## 구독 전용 최소 MQTT 3.1.1 클라이언트 (TCP).
##
## - 외부 애드온 없이 StreamPeerTCP 로 동작합니다. 스레드를 쓰지 않으며,
##   매 프레임 poll() 을 호출해 송수신을 처리합니다 (non-blocking).
## - 구독은 QoS 0 으로만 요청합니다. 브로커는 retained/QoS 1 메시지도 QoS 0 으로
##   낮춰 보내므로 PUBACK 이 필요 없습니다. (방어적으로 QoS 1 수신 시 PUBACK 응답)
## - Clean Session 으로 접속하고, 접속할 때마다 구독을 다시 요청합니다.
## - TCP 는 스트림이므로 받은 바이트를 버퍼에 모은 뒤 Remaining Length 로 패킷을 자릅니다.
## - 재연결 정책은 이 클래스가 아니라 사용하는 쪽(CncTwinLink)이 정합니다.
##
## 명세: http://docs.oasis-open.org/mqtt/mqtt/v3.1.1/mqtt-v3.1.1.html

signal connected
## 연결 실패/끊김. 직접 disconnect_from_host() 한 경우에는 발생하지 않습니다.
signal disconnected(reason: String)
signal message_received(topic: String, payload: PackedByteArray)

enum State { DISCONNECTED, TCP_CONNECTING, AWAITING_CONNACK, CONNECTED }

const TYPE_CONNECT := 1
const TYPE_CONNACK := 2
const TYPE_PUBLISH := 3
const TYPE_PUBACK := 4
const TYPE_SUBSCRIBE := 8
const TYPE_SUBACK := 9
const TYPE_PINGREQ := 12
const TYPE_PINGRESP := 13
const TYPE_DISCONNECT := 14

## 이보다 큰 패킷은 비정상으로 보고 연결을 끊습니다 (텔레메트리는 200바이트 내외).
const MAX_PACKET_SIZE := 256 * 1024

var client_id: String = ""
## 브로커에 알리는 keepalive(초). 절반 주기로 PINGREQ 를 보내고,
## 1.5배 동안 아무것도 받지 못하면 연결이 죽은 것으로 판단합니다.
var keepalive_s: int = 10
## TCP 연결 + CONNACK 수신까지 허용 시간(초).
var connect_timeout_s: float = 3.0

var _tcp: StreamPeerTCP = null
var _state: State = State.DISCONNECTED
var _buf := PackedByteArray()
var _subscriptions: Array[String] = []
var _next_packet_id := 1
var _state_since_ms := 0
var _last_rx_ms := 0
var _last_tx_ms := 0


func get_state() -> State:
	return _state


func is_connected_to_broker() -> bool:
	return _state == State.CONNECTED


## 비동기 접속을 시작합니다. 결과는 connected / disconnected 시그널로 옵니다.
func connect_to_host(host: String, port: int) -> Error:
	_close()
	if client_id.is_empty():
		client_id = "godot-%08x" % (randi() & 0x7FFFFFFF)
	_tcp = StreamPeerTCP.new()
	var err := _tcp.connect_to_host(host, port)
	if err != OK:
		_tcp = null
		return err
	_set_state(State.TCP_CONNECTING)
	return OK


## 구독할 토픽을 등록합니다. 이미 연결되어 있으면 즉시, 아니면 접속 직후 요청합니다.
func subscribe(topic: String) -> void:
	if topic in _subscriptions:
		return
	_subscriptions.append(topic)
	if _state == State.CONNECTED:
		_send(encode_subscribe(_take_packet_id(), topic, 0))


## 정상 종료. disconnected 시그널은 발생하지 않습니다.
func disconnect_from_host() -> void:
	if _state == State.CONNECTED:
		_send(encode_disconnect())
	_close()


## 매 프레임 호출하세요.
func poll() -> void:
	if _state == State.DISCONNECTED or _tcp == null:
		return
	_tcp.poll()
	var status := _tcp.get_status()
	var now := Time.get_ticks_msec()

	if _state == State.TCP_CONNECTING:
		match status:
			StreamPeerTCP.STATUS_CONNECTED:
				_tcp.set_no_delay(true)
				_set_state(State.AWAITING_CONNACK)
				_last_rx_ms = now
				_send(encode_connect(client_id, keepalive_s))
			StreamPeerTCP.STATUS_CONNECTING:
				if now - _state_since_ms > int(connect_timeout_s * 1000.0):
					_fail("TCP 연결 시간 초과")
			_:
				_fail("TCP 연결 실패 (브로커가 실행 중인지 확인하세요)")
		return

	if status != StreamPeerTCP.STATUS_CONNECTED:
		_fail("TCP 연결 끊김")
		return

	if not _read_available():
		return

	now = Time.get_ticks_msec()
	if _state == State.AWAITING_CONNACK:
		if now - _state_since_ms > int(connect_timeout_s * 1000.0):
			_fail("CONNACK 응답 시간 초과")
		return

	if _state == State.CONNECTED and keepalive_s > 0:
		if now - _last_rx_ms > keepalive_s * 1500:
			_fail("keepalive 시간 동안 브로커 응답 없음")
			return
		if now - _last_tx_ms >= keepalive_s * 500:
			_send(encode_pingreq())


# --------------------------------------------------------------------- 내부

func _set_state(s: State) -> void:
	_state = s
	_state_since_ms = Time.get_ticks_msec()


func _close() -> void:
	if _tcp != null:
		_tcp.disconnect_from_host()
	_tcp = null
	_buf = PackedByteArray()
	_set_state(State.DISCONNECTED)


func _fail(reason: String) -> void:
	var was_active := _state != State.DISCONNECTED
	_close()
	if was_active:
		disconnected.emit(reason)


func _send(data: PackedByteArray) -> void:
	if _tcp == null:
		return
	var err := _tcp.put_data(data)
	if err != OK:
		_fail("전송 실패 (%s)" % error_string(err))
		return
	_last_tx_ms = Time.get_ticks_msec()


func _take_packet_id() -> int:
	var pid := _next_packet_id
	_next_packet_id = _next_packet_id % 65535 + 1
	return pid


## 받은 바이트를 버퍼에 붙이고 완성된 패킷을 모두 처리합니다. 연결이 끊기면 false.
func _read_available() -> bool:
	var n := _tcp.get_available_bytes()
	if n > 0:
		var res: Array = _tcp.get_partial_data(n)
		if res[0] != OK:
			_fail("수신 실패 (%s)" % error_string(res[0]))
			return false
		_buf.append_array(res[1])
		_last_rx_ms = Time.get_ticks_msec()

	while true:
		var pkt := parse_packet(_buf)
		if pkt.is_empty():
			break  # 아직 패킷이 다 오지 않음
		if pkt.has("error"):
			_fail(pkt["error"])
			return false
		_buf = _buf.slice(pkt["size"])
		_handle_packet(pkt)
		if _state == State.DISCONNECTED:
			return false
	return true


func _handle_packet(pkt: Dictionary) -> void:
	var type: int = pkt["type"]
	var body: PackedByteArray = pkt["body"]

	if _state == State.AWAITING_CONNACK:
		if type != TYPE_CONNACK:
			_fail("CONNACK 전에 다른 패킷 수신 (type=%d)" % type)
			return
		if body.size() != 2:
			_fail("잘못된 CONNACK")
			return
		if body[1] != 0:
			_fail("브로커가 접속 거부 (CONNACK rc=%d)" % body[1])
			return
		_set_state(State.CONNECTED)
		for topic in _subscriptions:
			_send(encode_subscribe(_take_packet_id(), topic, 0))
		if _state == State.CONNECTED:
			connected.emit()
		return

	match type:
		TYPE_PUBLISH:
			var pub := parse_publish(pkt["flags"], body)
			if pub.has("error"):
				_fail(pub["error"])
				return
			if pub["qos"] == 1:
				_send(encode_puback(pub["packet_id"]))
			message_received.emit(pub["topic"], pub["payload"])
		TYPE_SUBACK:
			for i in range(2, body.size()):
				if body[i] == 0x80:
					push_warning("MQTT 구독 거부됨: %s" % str(_subscriptions))
		TYPE_PINGRESP:
			pass  # _last_rx_ms 는 수신 시 이미 갱신됨
		_:
			pass  # 구독 전용 클라이언트에서 쓰지 않는 패킷은 무시


# --------------------------------------------------------------------- 패킷 인코딩/파싱 (static: 단위 테스트 대상)

static func encode_remaining_length(n: int) -> PackedByteArray:
	var out := PackedByteArray()
	while true:
		var b := n & 0x7F
		n = n >> 7
		if n > 0:
			b |= 0x80
		out.append(b)
		if n == 0:
			break
	return out


static func encode_string(s: String) -> PackedByteArray:
	var utf8 := s.to_utf8_buffer()
	var out := PackedByteArray([utf8.size() >> 8, utf8.size() & 0xFF])
	out.append_array(utf8)
	return out


static func _fixed_header(first_byte: int, body: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([first_byte])
	out.append_array(encode_remaining_length(body.size()))
	out.append_array(body)
	return out


static func encode_connect(cid: String, keepalive: int) -> PackedByteArray:
	var body := encode_string("MQTT")
	body.append(4)  # protocol level 4 = MQTT 3.1.1
	body.append(0x02)  # connect flags: Clean Session (인증/Will 없음)
	body.append((keepalive >> 8) & 0xFF)
	body.append(keepalive & 0xFF)
	body.append_array(encode_string(cid))
	return _fixed_header(TYPE_CONNECT << 4, body)


static func encode_subscribe(packet_id: int, topic: String, qos: int = 0) -> PackedByteArray:
	var body := PackedByteArray([packet_id >> 8, packet_id & 0xFF])
	body.append_array(encode_string(topic))
	body.append(qos)
	return _fixed_header((TYPE_SUBSCRIBE << 4) | 0x02, body)  # SUBSCRIBE 는 flags 0010 고정


static func encode_puback(packet_id: int) -> PackedByteArray:
	return PackedByteArray([TYPE_PUBACK << 4, 2, packet_id >> 8, packet_id & 0xFF])


static func encode_pingreq() -> PackedByteArray:
	return PackedByteArray([TYPE_PINGREQ << 4, 0])


static func encode_disconnect() -> PackedByteArray:
	return PackedByteArray([TYPE_DISCONNECT << 4, 0])


## 버퍼 앞부분에서 패킷 하나를 파싱합니다.
## 반환: {} = 아직 다 오지 않음, {"error": ...} = 비정상,
##       {"type", "flags", "body", "size"(소비할 바이트 수)}
static func parse_packet(buf: PackedByteArray) -> Dictionary:
	if buf.size() < 2:
		return {}
	var value := 0
	var shift := 0
	var i := 1
	while true:
		if i > 4:
			return {"error": "잘못된 Remaining Length"}
		if i >= buf.size():
			return {}
		var b := buf[i]
		value |= (b & 0x7F) << shift
		shift += 7
		i += 1
		if (b & 0x80) == 0:
			break
	if value > MAX_PACKET_SIZE:
		return {"error": "패킷이 너무 큼 (%d bytes)" % value}
	var total := i + value
	if buf.size() < total:
		return {}
	return {
		"type": buf[0] >> 4,
		"flags": buf[0] & 0x0F,
		"body": buf.slice(i, total),
		"size": total,
	}


## PUBLISH 가변 헤더 + 페이로드 파싱.
## 반환: {"topic", "qos", "retain", "packet_id", "payload"} 또는 {"error": ...}
static func parse_publish(flags: int, body: PackedByteArray) -> Dictionary:
	var qos := (flags >> 1) & 0x03
	if qos == 3:
		return {"error": "잘못된 PUBLISH QoS"}
	if body.size() < 2:
		return {"error": "잘못된 PUBLISH"}
	var tlen := (body[0] << 8) | body[1]
	var pos := 2 + tlen
	if body.size() < pos:
		return {"error": "잘못된 PUBLISH 토픽 길이"}
	var topic := body.slice(2, pos).get_string_from_utf8()
	var packet_id := 0
	if qos > 0:
		if body.size() < pos + 2:
			return {"error": "PUBLISH packet id 없음"}
		packet_id = (body[pos] << 8) | body[pos + 1]
		pos += 2
	return {
		"topic": topic,
		"qos": qos,
		"retain": (flags & 0x01) == 1,
		"packet_id": packet_id,
		"payload": body.slice(pos),
	}
