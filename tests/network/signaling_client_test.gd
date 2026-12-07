extends "res://tests/test_case.gd"

const SignalingClient = preload("res://src/network/signaling_client.gd")

var _now_msec := 1000
var _socket_queue: Array = []


class FakeSocket extends RefCounted:
	var ready_state := 0
	var connect_urls: Array[String] = []
	var sent: Array[String] = []
	var inbound: Array[PackedByteArray] = []
	var close_code := -1
	var close_reason := ""

	func connect_to_url(url: String) -> Error:
		connect_urls.append(url)
		return OK

	func poll() -> Error:
		return OK

	func get_ready_state() -> int:
		return ready_state

	func send_text(message: String) -> Error:
		sent.append(message)
		return OK

	func get_available_packet_count() -> int:
		return inbound.size()

	func get_packet() -> PackedByteArray:
		return inbound.pop_front()

	func close(code: int = 1000, reason: String = "") -> void:
		close_code = code
		close_reason = reason
		ready_state = 3

	func open() -> void:
		ready_state = 1

	func queue_message(message: Dictionary) -> void:
		inbound.append(JSON.stringify(message).to_utf8_buffer())


class VoidPollSocket extends RefCounted:
	var ready_state := 0

	func connect_to_url(_url: String) -> Error:
		return OK

	func poll() -> void:
		pass

	func get_ready_state() -> int:
		return ready_state

	func send_text(_message: String) -> Error:
		return OK

	func get_available_packet_count() -> int:
		return 0

	func get_packet() -> PackedByteArray:
		return PackedByteArray()

	func close(_code: int = 1000, _reason: String = "") -> void:
		ready_state = 3


func before_each() -> void:
	_now_msec = 1000
	_socket_queue.clear()


func test_socket_poll_supports_the_real_void_return_contract() -> void:
	_socket_queue.append(VoidPollSocket.new())
	var client = _client()
	assert_eq(client.begin_host("ws://127.0.0.1:9"), OK)
	client.poll()
	assert_eq(client.state, SignalingClient.State.CONNECTING)


func test_host_sends_an_authenticated_room_close() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client()
	assert_eq(client.begin_host("wss://signal.example"), OK)
	socket.open()
	client.poll()
	socket.queue_message(_server("room_created", {"code": "AB3D5F", "host_token": "host-secret"}))
	client.poll()
	assert_true(client.has_method("close_room"), "The host must explicitly close its room")
	if client.has_method("close_room"):
		assert_eq(client.call("close_room"), OK)
		assert_eq(_sent(socket, 1), {
			"v": 1, "type": "close_room", "code": "AB3D5F", "host_token": "host-secret",
		})
		assert_eq(socket.ready_state, 1, "Keep signaling open for the server acknowledgement")


func test_host_receives_code_approves_join_and_routes_signals() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client()
	var requested: Array = []
	var routed: Array = []
	client.join_requested.connect(func(peer_id, role, nonce, display_name, reconnect_player_id):
		requested.append([peer_id, role, nonce, display_name, reconnect_player_id])
	)
	client.signal_received.connect(func(type, peer_id, payload):
		routed.append([type, peer_id, payload])
	)

	assert_eq(client.begin_host("wss://signal.example"), OK)
	socket.open()
	client.poll()
	assert_eq(_sent(socket, 0), {"v": 1, "type": "host_room"})

	socket.queue_message(_server("room_created", {
		"code": "AB3D5F", "host_token": "host-secret",
	}))
	client.poll()
	assert_eq(client.state, SignalingClient.State.READY)
	assert_eq(client.room_code, "AB3D5F")

	socket.queue_message(_server("join_requested", {
		"code": "AB3D5F", "peer_id": "peer-1", "role": "active",
		"join_nonce": "nonce-1", "display_name": "Mira",
	}))
	client.poll()
	assert_eq(requested, [["peer-1", "active", "nonce-1", "Mira", ""]])
	assert_eq(client.approve_join("nonce-1"), OK)
	assert_eq(_sent(socket, 1), {
		"v": 1, "type": "approve_join", "code": "AB3D5F",
		"host_token": "host-secret", "join_nonce": "nonce-1",
	})

	assert_eq(client.send_signal("peer-1", "answer", {"sdp": "answer-sdp"}), OK)
	assert_eq(_sent(socket, 2)["peer_id"], "peer-1")
	assert_eq(_sent(socket, 2)["host_token"], "host-secret")
	socket.queue_message(_server("ice_candidate", {
		"code": "AB3D5F", "peer_id": "peer-1",
		"payload": {"media": "0", "index": 0, "name": "candidate"},
	}))
	client.poll()
	assert_eq(routed[0][0], "ice_candidate")
	assert_eq(routed[0][1], "peer-1")


func test_join_sends_role_then_uses_approved_nonce_for_offer_and_answer() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client()
	var approved: Array = []
	var routed: Array = []
	client.join_approved.connect(func(peer_id, role): approved.append([peer_id, role]))
	client.signal_received.connect(func(type, peer_id, payload):
		routed.append([type, peer_id, payload])
	)

	assert_eq(client.begin_join(
		"wss://signal.example", "ab3d5f", "spectator", "Mira", "old-player"
	), OK)
	socket.open()
	client.poll()
	assert_eq(_sent(socket, 0), {
		"v": 1, "type": "join_room", "code": "AB3D5F", "role": "spectator",
		"display_name": "Mira",
		"reconnect_player_id": "old-player",
	})
	socket.queue_message(_server("join_pending", {
		"code": "AB3D5F", "role": "spectator", "join_nonce": "nonce-2",
		"peer_id": "peer-2",
	}))
	socket.queue_message(_server("join_approved", {
		"code": "AB3D5F", "role": "spectator", "join_nonce": "nonce-2",
		"peer_id": "peer-2",
	}))
	client.poll()
	assert_eq(client.state, SignalingClient.State.READY)
	assert_eq(approved, [["peer-2", "spectator"]])

	assert_eq(client.send_signal("host", "offer", {"sdp": "offer-sdp"}), OK)
	assert_eq(_sent(socket, 1), {
		"v": 1, "type": "offer", "code": "AB3D5F", "join_nonce": "nonce-2",
		"payload": {"sdp": "offer-sdp"},
	})
	socket.queue_message(_server("answer", {
		"code": "AB3D5F", "peer_id": "peer-2", "payload": {"sdp": "answer-sdp"},
	}))
	client.poll()
	assert_eq(routed, [["answer", "peer-2", {"sdp": "answer-sdp"}]])


func test_room_errors_host_close_and_timeout_have_bounded_failure_states() -> void:
	for server_error in ["room_not_found", "active_seats_full", "spectator_slots_full"]:
		var socket := FakeSocket.new()
		_socket_queue.append(socket)
		var client = _client()
		var failures: Array[String] = []
		client.failed.connect(func(reason): failures.append(reason))
		client.begin_join("wss://signal.example", "AB3D5F", "active")
		socket.open()
		client.poll()
		socket.queue_message(_server("error", {"error": server_error}))
		client.poll()
		assert_eq(failures, [server_error])
		assert_eq(client.state, SignalingClient.State.FAILED)
		assert_eq(socket.close_code, 4000, "Use a browser-valid application error code")
		assert_eq(socket.close_reason, "signaling_failed")

	var close_socket := FakeSocket.new()
	_socket_queue.append(close_socket)
	var close_client = _client()
	var close_failures: Array[String] = []
	close_client.failed.connect(func(reason): close_failures.append(reason))
	close_client.begin_join("wss://signal.example", "AB3D5F", "active")
	close_socket.open()
	close_client.poll()
	close_socket.queue_message(_server("room_closed", {"code": "AB3D5F"}))
	close_client.poll()
	assert_eq(close_failures, ["host_closed"])
	assert_eq(close_socket.close_code, 1000, "The browser must accept an orderly room closure")
	assert_eq(close_socket.close_reason, "room_closed")

	var timeout_socket := FakeSocket.new()
	_socket_queue.append(timeout_socket)
	var timeout_client = _client(50)
	var timeout_failures: Array[String] = []
	timeout_client.failed.connect(func(reason): timeout_failures.append(reason))
	timeout_client.begin_host("wss://signal.example")
	_now_msec += 51
	timeout_client.poll()
	assert_eq(timeout_failures, ["signaling_timeout"])
	assert_eq(timeout_socket.ready_state, 3)


func test_default_websocket_budget_leaves_time_for_fallback_before_the_room_reply_deadline() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client := SignalingClient.new(Callable(self, "_make_socket"), Callable(self, "_now"))
	var failures: Array[String] = []
	client.failed.connect(func(reason): failures.append(reason))
	assert_eq(client.begin_host("wss://signal.example"), OK)
	_now_msec += 11_000
	client.poll()
	assert_eq(client.state, SignalingClient.State.CONNECTING)
	assert_true(failures.is_empty())
	socket.open()
	client.poll()
	assert_eq(client.state, SignalingClient.State.WAITING)
	_now_msec += 10_001
	client.poll()
	assert_eq(failures, ["signaling_timeout"])
	assert_eq(client.state, SignalingClient.State.FAILED)


func test_join_can_time_out_after_the_room_service_acknowledges_the_request() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client(50)
	var failures: Array[String] = []
	client.failed.connect(func(reason): failures.append(reason))
	assert_eq(client.begin_join("wss://signal.example", "AB3D5F", "active"), OK)
	socket.open()
	client.poll()
	_now_msec += 40
	socket.queue_message(_server("join_pending", {
		"code": "AB3D5F", "role": "active", "peer_id": "peer-1", "join_nonce": "nonce-1",
	}))
	client.poll()
	_now_msec += 11
	client.poll()
	assert_eq(client.state, SignalingClient.State.WAITING)
	assert_true(failures.is_empty())
	_now_msec += 40
	client.poll()
	assert_eq(failures, ["signaling_timeout"])
	assert_eq(socket.ready_state, 3)


func test_reconnect_preserves_host_room_credentials() -> void:
	var first := FakeSocket.new()
	var second := FakeSocket.new()
	_socket_queue.append(first)
	_socket_queue.append(second)
	var client = _client()
	client.begin_host("wss://signal.example")
	first.open()
	client.poll()
	first.queue_message(_server("room_created", {
		"code": "AB3D5F", "host_token": "host-secret",
	}))
	client.poll()

	assert_eq(client.reconnect(), OK)
	second.open()
	client.poll()
	assert_eq(_sent(second, 0), {
		"v": 1, "type": "host_room", "code": "AB3D5F",
		"host_token": "host-secret", "reconnect": true,
	})


func test_host_accepts_canonical_ice_servers_before_announcing_the_room() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client()
	var order: Array = []
	client.ice_servers_received.connect(func(servers, relay_available):
		order.append(["ice", servers, relay_available])
	)
	client.room_created.connect(func(code): order.append(["room", code]))

	assert_eq(client.begin_host("wss://signal.example"), OK)
	socket.open()
	client.poll()
	socket.queue_message(_server("room_created", {
		"code": "AB3D5F",
		"host_token": "host-secret",
		"relay_available": true,
		"ice_servers": [
			{"urls": ["stun:stun.cloudflare.com:3478"], "ignored": "remove-me"},
			{
				"urls": ["turn:turn.cloudflare.com:3478?transport=udp"],
				"username": "temporary-user",
				"credential": "temporary-password",
				"provider_detail": "remove-me",
			},
		],
	}))
	client.poll()

	assert_eq(order, [
		["ice", [
			{"urls": ["stun:stun.cloudflare.com:3478"]},
			{
				"urls": ["turn:turn.cloudflare.com:3478?transport=udp"],
				"username": "temporary-user",
				"credential": "temporary-password",
			},
		], true],
		["room", "AB3D5F"],
	])
	assert_eq(client.state, SignalingClient.State.READY)


func test_joiner_accepts_turn_credentials_before_announcing_approval() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client()
	var order: Array = []
	client.ice_servers_received.connect(func(servers, relay_available):
		order.append(["ice", servers, relay_available])
	)
	client.join_approved.connect(func(approved_peer_id, approved_role):
		order.append(["approved", approved_peer_id, approved_role])
	)

	assert_eq(client.begin_join(
		"wss://signal.example", "AB3D5F", "active", "Mira"
	), OK)
	socket.open()
	client.poll()
	socket.queue_message(_server("join_pending", {
		"code": "AB3D5F", "role": "active", "join_nonce": "nonce-2",
		"peer_id": "peer-2",
	}))
	socket.queue_message(_server("join_approved", {
		"code": "AB3D5F", "role": "active", "join_nonce": "nonce-2",
		"peer_id": "peer-2", "relay_available": true,
		"ice_servers": [{
			"urls": ["turns:turn.cloudflare.com:5349?transport=tcp"],
			"username": "join-user", "credential": "join-password",
		}],
	}))
	client.poll()

	assert_eq(order, [
		["ice", [{
			"urls": ["turns:turn.cloudflare.com:5349?transport=tcp"],
			"username": "join-user", "credential": "join-password",
		}], true],
		["approved", "peer-2", "active"],
	])


func test_legacy_signaling_payload_without_ice_fields_remains_compatible() -> void:
	var socket := FakeSocket.new()
	_socket_queue.append(socket)
	var client = _client()
	var ice_events: Array = []
	client.ice_servers_received.connect(func(servers, relay_available):
		ice_events.append([servers, relay_available])
	)

	client.begin_host("wss://signal.example")
	socket.open()
	client.poll()
	socket.queue_message(_server("room_created", {
		"code": "AB3D5F", "host_token": "host-secret",
	}))
	client.poll()

	assert_eq(client.state, SignalingClient.State.READY)
	assert_eq(client.room_code, "AB3D5F")
	assert_eq(ice_events, [])


func test_malformed_oversized_or_unpaired_ice_data_fails_the_signaling_client() -> void:
	var malformed_payloads: Array = [
		{"ice_servers": [], "relay_available": false},
		{"ice_servers": [{"urls": ["stun:one"]}]},
		{"relay_available": false},
		{"ice_servers": [{"urls": ["stun:one"]}], "relay_available": "false"},
		{
			"ice_servers": [{
				"urls": ["turn:relay.example"], "username": "missing-credential",
			}],
			"relay_available": true,
		},
		{
			"ice_servers": [{
				"urls": [
					"stun:1", "stun:2", "stun:3", "stun:4", "stun:5",
					"stun:6", "stun:7", "stun:8", "stun:9",
				],
			}],
			"relay_available": false,
		},
		{
			"ice_servers": [{"urls": ["x".repeat(2049)]}],
			"relay_available": false,
		},
		{
			"ice_servers": [{"urls": ["stun:only"]}],
			"relay_available": true,
		},
	]

	for payload in malformed_payloads:
		var socket := FakeSocket.new()
		_socket_queue.append(socket)
		var client = _client()
		var failures: Array[String] = []
		client.failed.connect(func(reason): failures.append(reason))
		client.begin_host("wss://signal.example")
		socket.open()
		client.poll()
		var message := {
			"code": "AB3D5F", "host_token": "host-secret",
		}
		message.merge(payload)
		socket.queue_message(_server("room_created", message))
		client.poll()
		assert_eq(failures, ["malformed_signaling_message"])
		assert_eq(client.state, SignalingClient.State.FAILED)


func _client(timeout_msec: int = 1000):
	return SignalingClient.new(
		Callable(self, "_make_socket"), Callable(self, "_now"), timeout_msec, timeout_msec
	)


func _make_socket():
	return _socket_queue.pop_front()


func _now() -> int:
	return _now_msec


func _server(type: String, fields: Dictionary) -> Dictionary:
	var result := {"v": 1, "type": type}
	result.merge(fields)
	return result


func _sent(socket: FakeSocket, index: int) -> Dictionary:
	var message: Dictionary = JSON.parse_string(socket.sent[index])
	message["v"] = int(message["v"])
	return message
