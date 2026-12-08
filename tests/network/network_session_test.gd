extends "res://tests/test_case.gd"

const GameTypes = preload("res://src/core/common/game_types.gd")
const Rational = preload("res://src/core/common/rational.gd")
const HalfCardState = preload("res://src/core/cards/half_card_state.gd")
const FullCardState = preload("res://src/core/cards/full_card_state.gd")
const AbilityDefinition = preload("res://src/core/abilities/ability_definition.gd")
const NormalHandDefinition = preload("res://src/core/scoring/normal_hand_definition.gd")
const CommandKinds = preload("res://src/core/commands/command_kinds.gd")
const GameCommand = preload("res://src/core/commands/game_command.gd")
const MatchConfig = preload("res://src/core/match/match_config.gd")
const MatchState = preload("res://src/core/match/match_state.gd")
const MatchController = preload("res://src/core/match/match_controller.gd")
const DomainEvent = preload("res://src/core/events/domain_event.gd")
const GameProtocol = preload("res://src/network/game_protocol.gd")
const HostNetworkSession = preload("res://src/network/host_network_session.gd")
const ClientNetworkSession = preload("res://src/network/client_network_session.gd")
const FakePeerTransport = preload("res://tests/network/fake_peer_transport.gd")
const SpectatorView = preload("res://src/core/match/spectator_view.gd")
const TableInk := preload("res://src/core/match/table_ink.gd")

var _now_msec := 100


func before_each() -> void:
	_now_msec = 100


func test_host_is_only_authority_and_deduplicates_network_message_ids() -> void:
	var state := MatchState.create(_config(), 77)
	var controller := MatchController.new(state)
	var transport := FakePeerTransport.new()
	var host = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)

	var command := _command_envelope("network-1", "one", "command-1", "set_ready", {"ready": true})
	transport.inject_message("peer-one", GameProtocol.encode(command))
	assert_eq(state.phase, GameTypes.Phase.MAIN_1)
	assert_false(state.players[&"one"].ready)
	assert_eq(state.accepted_command_ids[&"one"].size(), 1)
	var peer_one_messages := _decoded_for(transport, "peer-one")
	assert_eq(peer_one_messages.map(func(message): return message.kind), [
		"command_result", "event_batch", "snapshot",
	])
	assert_true(peer_one_messages[0]["payload"]["accepted"])
	assert_eq(_decoded_for(transport, "peer-two").map(func(message): return message.kind), [
		"event_batch", "snapshot",
	])
	var peer_one_snapshot := _latest_snapshot(transport, "peer-one")
	assert_true(peer_one_snapshot.players[0].has("hand_count"))
	assert_false(peer_one_snapshot.players[0].has("hand"))

	transport.inject_message("peer-one", GameProtocol.encode(command))
	assert_eq(state.accepted_command_ids[&"one"].size(), 1)
	assert_eq(_decoded_for(transport, "peer-one").size(), 4)

	transport.clear_sent()
	transport.inject_message("peer-one", GameProtocol.encode(
		_command_envelope("network-2", "two", "command-2", "set_ready", {"ready": true})
	))
	var mismatch_messages := _decoded_for(transport, "peer-one")
	assert_eq(mismatch_messages.size(), 1)
	if mismatch_messages.is_empty():
		return
	var mismatch: Dictionary = mismatch_messages[0]
	assert_false(mismatch["payload"]["accepted"])
	assert_eq(mismatch["payload"]["error_code"], "sender_mismatch")
	assert_false(state.players[&"two"].ready)

	transport.clear_sent()
	transport.inject_message("peer-one", GameProtocol.encode(
		_command_envelope("network-3", "one", "command-3", "not_a_command", {})
	))
	assert_eq(_decoded_for(transport, "peer-one").size(), 1)
	assert_eq(_decoded_for(transport, "peer-two"), [])
	assert_false(_decoded_for(transport, "peer-one")[0]["payload"]["accepted"])


func test_clients_cannot_author_events_or_snapshots() -> void:
	for forbidden_kind in ["event_batch", "snapshot"]:
		var controller := MatchController.new(MatchState.create(_config(), 88))
		var transport := FakePeerTransport.new()
		var host = _host(controller, transport)
		host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
		transport.inject_message("peer-one", GameProtocol.encode(_envelope(
			forbidden_kind, "forbidden-%s" % forbidden_kind, "one", {}
		)))
		assert_eq(transport.closed, [{
			"peer_id": "peer-one", "reason": "protocol_violation",
		}])


func test_tomato_reaches_host_opponent_and_spectator_without_snapshots_or_sequences() -> void:
	var state := MatchState.create(_config(), 85)
	var controller := MatchController.new(state)
	controller.begin_match(_now())
	var host_transport := FakePeerTransport.new()
	var guest_transport := FakePeerTransport.new()
	var host: HostNetworkSession = _host(controller, host_transport)
	var guest := ClientNetworkSession.new(guest_transport, "host", "match-1", &"one")
	assert_eq(host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER), OK)
	assert_eq(host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER), OK)
	assert_eq(host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR), OK)
	var history := state.public_history.duplicate(true)
	var payload := {
		"board_uv": [0.25, 0.75], "target_player_id": "two", "face_uv": [0.5, 0.5],
		"variant": 1, "flight_msec": 431,
	}
	var received := []
	var local_received := []
	var view_updates := []
	guest.latest_snapshot = {"spectator_views": {}}
	host.tomato_thrown.connect(func(event: Dictionary): local_received.append(event))
	guest.tomato_thrown.connect(func(event: Dictionary): received.append(event))
	guest.spectator_views_received.connect(func(views: Dictionary): view_updates.append(views))

	assert_eq(guest.send_tomato(payload), OK)
	assert_eq(guest_transport.sent.size(), 1)
	var request := _decoded_for(guest_transport, "host")[0] as Dictionary
	assert_eq(request.kind, "view_update")
	assert_eq(request.payload, {"tomato_throw": payload})
	assert_eq(SpectatorView.from_player(state, &"one", request.payload), {}, "Legacy hosts ignore the request.")
	host_transport.inject_message("peer-one", guest_transport.sent[0].bytes)
	var expected := payload.duplicate()
	expected["source_player_id"] = "one"
	for id in ["peer-one", "peer-two", "peer-watch"]:
		var messages := _decoded_for(host_transport, id)
		assert_eq(messages.map(func(message): return message.kind), ["view_update"])
		if not messages.is_empty():
			assert_eq(messages[0].payload, {"views": {}, "tomato_thrown": expected})
	assert_eq(local_received, [expected])
	for entry in host_transport.sent:
		if entry.peer_id == "peer-one":
			guest_transport.inject_message("host", entry.bytes)
	assert_eq(received, [expected])
	assert_eq(view_updates, [], "New clients keep a tomato out of normal spectator updates.")
	assert_eq(guest.expected_sequence, 1)
	assert_eq(guest.latest_snapshot, {"spectator_views": {}})
	assert_eq(state.public_history, history)
	host_transport.clear_sent()
	host.throw_tomato(&"two", {"board_uv": [0.1, 0.9], "target_player_id": "", "variant": 0})
	assert_eq(_decoded_for(host_transport, "peer-one").map(func(message): return message.kind), ["view_update"])
	assert_eq(local_received[-1].source_player_id, "two")


func test_host_rejects_tomato_throws_from_ineligible_sources_or_invalid_coordinates() -> void:
	var state := MatchState.create(_config(), 86)
	state.config.match_started = false
	var controller := MatchController.new(state)
	var transport := FakePeerTransport.new()
	var host: HostNetworkSession = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR)
	var miss := {"board_uv": [0.25, 0.75], "target_player_id": "", "variant": 0}
	var before_start := _encode_tomato_request("pre", "one", miss)
	assert_false(before_start.is_empty())
	if before_start.is_empty():
		return
	transport.inject_message("peer-one", before_start)
	assert_eq(transport.sent, [])
	controller.begin_match(_now())
	for invalid in [
		miss.merged({"board_uv": [0.25, 1.01]}, true),
		miss.merged({"board_uv": [true, 0.5]}, true),
		miss.merged({"board_uv": [0.25]}, true),
		miss.merged({"face_uv": [0.25, 0.75]}),
		miss.merged({"source_player_id": "two"}),
		miss.merged({"variant": 2}, true),
		miss.merged({"flight_msec": 199}),
		miss.merged({"flight_msec": 801}),
		miss.merged({"flight_msec": "500"}),
		miss.merged({"target_player_id": "watcher", "face_uv": [0.4, 0.5]}, true),
		miss.merged({"target_player_id": "two"}, true),
	]:
		transport.inject_message("peer-one", _encode_tomato_request("bad", "one", invalid))
	transport.inject_message("peer-one", _encode_tomato_request("spoof", "two", miss))
	transport.inject_message("peer-watch", _encode_tomato_request("watch", "watcher", miss))
	state.players[&"one"].connected = false
	transport.inject_message("peer-one", _encode_tomato_request("offline", "one", miss))
	state.players[&"one"].connected = true
	state.players[&"two"].pending = true
	var hit := miss.merged({"target_player_id": "two", "face_uv": [0.25, 0.5]}, true)
	transport.inject_message("peer-one", _encode_tomato_request("pending", "one", hit))
	assert_eq(transport.sent, [])
	for key in ["tomato_throw", "tomato_thrown"]:
		transport.inject_message("peer-one", GameProtocol.encode(_envelope("view_update", "mixed", "one", {
			"round_number": state.round_number, "phase": state.phase, key: miss,
		})))
	assert_eq(host._live_views, {}, "A malformed or misdirected cosmetic packet cannot overwrite a spectator view.")
	assert_eq(transport.sent, [])
	transport.send_error = ERR_BUSY
	transport.inject_message("peer-one", _encode_tomato_request("blocked", "one", miss))
	assert_eq(transport.closed, [])
	transport.send_error = OK
	host.poll()
	assert_eq(transport.sent, [], "Cosmetic effects are not queued behind game traffic.")
	state.frozen = true
	transport.inject_message("peer-one", _encode_tomato_request("frozen", "one", miss))
	assert_eq(transport.sent, [])


func test_piano_press_and_release_reach_active_players_and_spectators() -> void:
	var state := MatchState.create(_config(), 89)
	var controller := MatchController.new(state)
	controller.begin_match(_now())
	var host_transport := FakePeerTransport.new()
	var guest_transport := FakePeerTransport.new()
	var host: HostNetworkSession = _host(controller, host_transport)
	var guest := ClientNetworkSession.new(guest_transport, "host", "match-1", &"one")
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR)
	var host_notes := []
	var guest_notes := []
	host.piano_note_changed.connect(func(event: Dictionary): host_notes.append(event))
	guest.piano_note_changed.connect(func(event: Dictionary): guest_notes.append(event))

	for pressed in [true, false]:
		assert_eq(guest.send_piano_note({"note": 48, "pressed": pressed}), OK)
		if not guest_transport.sent.is_empty():
			host_transport.inject_message("peer-one", guest_transport.sent[-1].bytes)
	for event in host_transport.sent:
		if event.peer_id == "peer-one":
			guest_transport.inject_message("host", event.bytes)

	var expected := [
		{"player_id": "one", "note": 48, "pressed": true},
		{"player_id": "one", "note": 48, "pressed": false},
	]
	assert_eq(host_notes, expected)
	assert_eq(guest_notes, expected)
	for peer_id in ["peer-one", "peer-two", "peer-watch"]:
		assert_eq(_decoded_for(host_transport, peer_id).map(func(message: Dictionary):
			return message.payload.get("piano_note_changed")
		), expected)
	assert_eq(guest.expected_sequence, 1)


func test_piano_retries_a_blocked_release_and_clears_notes_on_disconnect() -> void:
	var state := MatchState.create(_config(), 90)
	var controller := MatchController.new(state)
	controller.begin_match(_now())
	var transport := FakePeerTransport.new()
	var host: HostNetworkSession = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.set_piano_note(&"one", {"note": 72, "pressed": true})
	var peer_notes := func():
		return _decoded_for(transport, "peer-two").map(func(message: Dictionary):
			return message.payload.get("piano_note_changed")
		).filter(func(event: Variant): return event is Dictionary)
	assert_eq(peer_notes.call().size(), 1)

	transport.send_error = ERR_BUSY
	host.set_piano_note(&"one", {"note": 72, "pressed": false})
	assert_eq(peer_notes.call().size(), 1)
	transport.send_error = OK
	host.poll()
	assert_eq(peer_notes.call(), [
		{"player_id": "one", "note": 72, "pressed": true},
		{"player_id": "one", "note": 72, "pressed": false},
	])

	_now_msec += 50
	host.set_piano_note(&"one", {"note": 60, "pressed": true})
	transport.close_with_reason("peer-one", "disconnected")
	assert_eq(peer_notes.call()[-1], {"player_id": "one", "note": 60, "pressed": false})
	assert_true(host._piano_notes.is_empty())


func test_rapid_piano_key_changes_keep_the_latest_held_note() -> void:
	var state := MatchState.create(_config(), 91)
	var controller := MatchController.new(state)
	controller.begin_match(_now())
	var host_transport := FakePeerTransport.new()
	var guest_transport := FakePeerTransport.new()
	var host: HostNetworkSession = _host(controller, host_transport)
	var guest := ClientNetworkSession.new(guest_transport, "host", "match-1", &"one")
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	var send_note := func(note: int, pressed: bool) -> void:
		assert_eq(guest.send_piano_note({"note": note, "pressed": pressed}), OK)
		host_transport.inject_message("peer-one", guest_transport.sent[-1].bytes)
	var peer_notes := func():
		return _decoded_for(host_transport, "peer-two").map(func(message: Dictionary):
			return message.payload.get("piano_note_changed")
		).filter(func(event: Variant): return event is Dictionary)

	send_note.call(48, true)
	send_note.call(48, false)
	send_note.call(50, true)
	send_note.call(50, false)
	send_note.call(52, true)
	_now_msec += HostNetworkSession.PIANO_PRESS_INTERVAL_MSEC - 1
	host.poll()
	assert_eq(peer_notes.call().size(), 2)
	_now_msec += 1
	host.poll()
	assert_eq(peer_notes.call(), [
		{"player_id": "one", "note": 48, "pressed": true},
		{"player_id": "one", "note": 48, "pressed": false},
		{"player_id": "one", "note": 52, "pressed": true},
	])

	send_note.call(52, false)
	send_note.call(53, true)
	send_note.call(53, false)
	_now_msec += HostNetworkSession.PIANO_PRESS_INTERVAL_MSEC
	host.poll()
	assert_eq(peer_notes.call().size(), 4)
	assert_eq(peer_notes.call()[-1], {"player_id": "one", "note": 52, "pressed": false})

	send_note.call(55, true)
	send_note.call(55, false)
	send_note.call(57, true)
	state.frozen = true
	host.publish_state_change()
	state.frozen = false
	_now_msec += HostNetworkSession.PIANO_PRESS_INTERVAL_MSEC
	host.poll()
	assert_eq(peer_notes.call().size(), 6, "The pending note must not start after the match resumes")
	host.close()
	guest.close()


func test_guest_replenishment_request_round_trips_through_public_reveal_and_history() -> void:
	var state := MatchState.create(_config(), 78)
	state.round_number = 2
	var player = state.players[&"one"]
	var removed: FullCardState = player.hand.pop_back()
	state.piles[removed.first.base_context].discard(removed.first)
	state.piles[removed.second.base_context].discard(removed.second)
	var controller := MatchController.new(state)
	var host_transport := FakePeerTransport.new()
	var guest_transport := FakePeerTransport.new()
	var host = _host(controller, host_transport)
	var guest := ClientNetworkSession.new(guest_transport, "host", "match-1", &"one")
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	var request := {GameTypes.Context.RISE: 2}
	var wire_request := {str(GameTypes.Context.RISE): 2}
	assert_eq(guest.submit_command("draw", {
		"command_id": "draw-command", "kind": "set_replenishment_request",
		"payload": {"request": request},
	}), OK)
	var guest_messages := _decoded_for(guest_transport, "host")
	assert_eq(guest_messages.size(), 1)
	if guest_messages.is_empty():
		return
	assert_eq(guest_messages[0].payload.payload.request, wire_request)
	assert_eq(request, {GameTypes.Context.RISE: 2}, "guest must keep the caller's request intact")
	host_transport.inject_message("peer-one", guest_transport.sent[0].bytes)
	assert_eq(state.start_requests.get(&"one"), request)
	assert_eq(_latest_snapshot(host_transport, "peer-two").get("replacement_requests"), {
		"one": wire_request,
	})

	host_transport.clear_sent()
	host_transport.inject_message("peer-one", GameProtocol.encode(_command_envelope(
		"ready", "one", "ready-command", "set_ready", {"ready": true}
	)))
	assert_eq(state.phase, GameTypes.Phase.MAIN_1)
	assert_eq(player.hand.size(), 6)
	assert_eq(host_transport.closed, [])
	var completed_request := {"0": 2, "1": 0, "2": 0}
	var recorded_reveals := state.public_history.filter(
		func(event): return event.kind == "replenishment_requests_revealed"
	)
	assert_eq(recorded_reveals.size(), 1)
	if recorded_reveals.size() == 1:
		assert_eq(recorded_reveals[0].payload.requests.one, {0: 2, 1: 0, 2: 0})
	for peer_id in ["peer-one", "peer-two"]:
		var reveals := []
		for message in _decoded_for(host_transport, peer_id):
			if message.kind == "event_batch":
				reveals.append_array(message.payload.events.filter(
					func(event): return event.kind == "replenishment_requests_revealed"
				))
		assert_eq(reveals.size(), 1)
		if reveals.size() == 1:
			assert_eq(reveals[0].payload.requests.one, completed_request)
		var history: Array = _latest_snapshot(host_transport, peer_id).get("public_history", [])
		var history_reveals := history.filter(
			func(event): return event.kind == "replenishment_requests_revealed"
		)
		assert_eq(history_reveals.size(), 1)
		if history_reveals.size() == 1:
			assert_eq(history_reveals[0].payload.requests.one, completed_request)


func test_host_rejects_noncanonical_and_unknown_replenishment_context_keys() -> void:
	var state := MatchState.create(_config(), 79)
	state.players[&"one"].hand.pop_back()
	var controller := MatchController.new(state)
	var transport := FakePeerTransport.new()
	var host = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	var invalid_requests := [{"0": 1, "00": 1}, {"01": 2}, {"+1": 2}, {"3": 2}]
	for index in range(invalid_requests.size()):
		transport.clear_sent()
		transport.inject_message("peer-one", GameProtocol.encode(_command_envelope(
			"invalid-draw-%d" % index, "one", "invalid-command-%d" % index,
			"set_replenishment_request", {"request": invalid_requests[index]}
		)))
		var messages := _decoded_for(transport, "peer-one")
		assert_eq(messages.size(), 1)
		if messages.size() == 1:
			assert_false(messages[0].payload.accepted)
			assert_eq(messages[0].payload.error_code, "unknown_context")
		assert_false(state.start_requests.has(&"one"))
	assert_eq(transport.closed, [])


func test_guest_rejects_duplicate_integer_and_string_replenishment_context_keys() -> void:
	var transport := FakePeerTransport.new()
	var guest := ClientNetworkSession.new(transport, "host", "match-1", &"one")
	assert_eq(guest.submit_command("draw", {
		"command_id": "draw-command", "kind": "set_replenishment_request",
		"payload": {"request": {0: 1, "0": 1}},
	}), ERR_INVALID_DATA)
	assert_eq(transport.sent, [])


func test_event_projection_never_leaks_owner_attacker_or_host_data() -> void:
	var controller := MatchController.new(MatchState.create(_config(), 99))
	var transport := FakePeerTransport.new()
	var host = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR)
	var events: Array[DomainEvent] = [
		DomainEvent.new(&"public_event", {"value": "public"}, &"public"),
		DomainEvent.new(&"owner_event", {"secret": "owner"}, &"player", &"one"),
		DomainEvent.new(&"attacker_event", {"secret": "attacker"}, &"player", &"two"),
		DomainEvent.new(&"host_event", {"secret": "host"}, &"host"),
	]

	host.publish_events(events)
	assert_eq(_event_kinds(transport, "peer-one"), ["public_event", "owner_event"])
	assert_eq(_event_kinds(transport, "peer-two"), ["public_event", "attacker_event"])
	assert_eq(_event_kinds(transport, "peer-watch"), ["public_event"])
	for entry in transport.sent:
		var outbound_events: Array = GameProtocol.decode(entry.bytes).envelope["payload"]["events"]
		assert_false(outbound_events.any(func(event): return event["kind"] == "host_event"))

	host.publish_events([DomainEvent.new(&"second_public", {}, &"public")])
	for peer_id in ["peer-one", "peer-two", "peer-watch"]:
		var messages := _decoded_for(transport, peer_id)
		assert_eq(messages[0]["payload"]["sequence"], 1)
		assert_eq(messages[1]["payload"]["sequence"], 2)


func test_client_orders_batches_buffers_small_gaps_and_requests_resync_for_large_gaps() -> void:
	var transport := FakePeerTransport.new()
	var client = ClientNetworkSession.new(transport, "host", "match-1", &"one")
	var applied: Array = []
	var resyncs: Array = []
	client.events_applied.connect(func(events, sequence): applied.append([sequence, events]))
	client.snapshot_resync_requested.connect(func(expected, received):
		resyncs.append([expected, received])
	)

	transport.inject_message("host", GameProtocol.encode(_event_envelope(2, "second")))
	assert_eq(applied, [])
	transport.inject_message("host", GameProtocol.encode(_event_envelope(1, "first")))
	assert_eq(applied.map(func(entry): return entry[0]), [1, 2])
	assert_eq(applied[0][1][0]["kind"], "first")
	assert_eq(applied[1][1][0]["kind"], "second")

	transport.inject_message("host", GameProtocol.encode(_event_envelope(20, "too-far")))
	assert_eq(resyncs, [[3, 20]])

	var snapshot := _envelope("snapshot", "snapshot-1", "host", {
		"sequence": 9, "state": {"phase": 2, "private_player_id": "one"},
	})
	transport.inject_message("host", GameProtocol.encode(snapshot))
	assert_eq(client.latest_snapshot["private_player_id"], "one")
	assert_eq(client.expected_sequence, 10)


func test_outbound_payload_and_queue_limits_disconnect_slow_peer() -> void:
	var controller := MatchController.new(MatchState.create(_config(), 111))
	var oversized_transport := FakePeerTransport.new()
	var oversized_host = _host(controller, oversized_transport)
	oversized_host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	oversized_host.publish_events([DomainEvent.new(
		&"huge", {"blob": "x".repeat(GameProtocol.MAX_ENVELOPE_BYTES)}, &"public"
	)])
	assert_eq(oversized_transport.closed, [{
		"peer_id": "peer-one", "reason": "protocol_payload_too_large",
	}])

	var slow_transport := FakePeerTransport.new()
	slow_transport.send_error = ERR_BUSY
	var slow_host = _host(controller, slow_transport)
	slow_host.register_peer("peer-slow", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	for index in range(HostNetworkSession.MAX_QUEUED_MESSAGES + 1):
		slow_host.publish_events([DomainEvent.new(
			&"queued", {"index": index}, &"public"
		)])
	assert_eq(slow_transport.closed[-1], {
		"peer_id": "peer-slow", "reason": "outbound_backpressure",
	})


func test_guest_deadline_draft_uses_the_newest_joker_choice_without_broadcasting_edits() -> void:
	var state := MatchState.create(_config(), 121)
	state.phase = GameTypes.Phase.HAND_PLAY
	state.phase_started_msec = -1
	state.phase_deadline_msec = -1
	var joker := HalfCardState.new(&"draft-joker", 0, 0, HalfCardState.NO_SUIT, GameTypes.HalfKind.JOKER)
	state.players[&"one"].hand[0] = FullCardState.new(
		&"draft-card", joker, HalfCardState.new(&"draft-normal", state.active_context, 5, GameTypes.Suit.MOUNTAIN)
	)
	var controller := MatchController.new(state)
	var transport := FakePeerTransport.new()
	var host = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	transport.clear_sent()
	for rank in [4, 6]:
		transport.inject_message("peer-one", GameProtocol.encode(_command_envelope(
			"draft-message-%d" % rank, "one", "draft-command-%d" % rank, "update_hand_draft", {
				"round_number": state.round_number,
				"cards": [{"card_id": "draft-card", "half_index": 0, "joker_choices": [
					{"half_index": 0, "context": state.active_context, "suit": 1, "rank": rank},
				]}],
			}
		)))
	var responses := _decoded_for(transport, "peer-one")
	assert_eq(responses.map(func(message): return message.kind), ["command_result", "command_result"])
	for response in responses:
		assert_true(response.payload.accepted)
	transport.inject_message("peer-one", GameProtocol.encode(_command_envelope(
		"inactive-draft-message", "one", "inactive-draft-command", "update_hand_draft", {
			"round_number": state.round_number,
			"cards": [{"card_id": "draft-card", "half_index": 0, "joker_choices": [
				{"half_index": 0, "context": GameTypes.Context.FALL, "suit": 2, "rank": 10},
			]}],
		}
	)))
	assert_eq(_decoded_for(transport, "peer-one")[-1].payload.error_code, "joker_context_not_active")
	assert_true(_decoded_for(transport, "peer-two").is_empty())
	assert_eq(joker.joker_rank, 0, "Private timed drafts do not change the live Joker")
	_now_msec = state.phase_deadline_msec
	host.poll()
	var reveal := _network_event(transport, "peer-two", "hand_revealed", "one")
	assert_false(reveal.is_empty())
	if not reveal.is_empty():
		assert_eq(reveal.payload.cards[0].halves[0].rank, 6)


func test_resolved_joker_reveal_is_sanitized_for_every_network_role() -> void:
	var state := MatchState.create(_config(), 121)
	state.active_context = GameTypes.Context.FALL
	state.phase = GameTypes.Phase.HAND_PLAY
	state.phase_started_msec = -1
	state.phase_deadline_msec = -1
	var joker := FullCardState.new(
		&"network-joker-card",
		HalfCardState.new(
			&"network-joker-half", GameTypes.Context.FLOURISH, 0, HalfCardState.NO_SUIT,
			GameTypes.HalfKind.JOKER
		),
		HalfCardState.new(
			&"network-normal-half", state.active_context, 5, GameTypes.Suit.MOUNTAIN
		),
	)
	state.players[&"one"].hand[0] = joker
	var controller := MatchController.new(state)
	var transport := FakePeerTransport.new()
	var host = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR)
	controller.submit(GameCommand.new(
		&"stage-one", &"one", CommandKinds.STAGE_HAND, {"cards": [{
			"card_id": joker.card_id,
			"half_index": 0,
			"joker_choices": [{
				"half_index": 0,
				"context": GameTypes.Context.FALL,
				"suit": GameTypes.Suit.SEA,
			}],
		}]}
	), 1)
	controller.submit(GameCommand.new(
		&"pass-two", &"two", CommandKinds.STAGE_HAND, {"cards": []}
	), 1)
	controller.submit(GameCommand.new(&"lock-one", &"one", CommandKinds.LOCK_HAND), 2)
	var resolved := controller.submit(GameCommand.new(
		&"lock-two", &"two", CommandKinds.LOCK_HAND
	), 2)
	host.publish_events(resolved.events)

	for peer_id in ["peer-one", "peer-two", "peer-watch"]:
		var reveal := _network_event(transport, peer_id, "hand_revealed", "one")
		assert_eq(reveal.payload.cards[0].halves[0].context, GameTypes.Context.FALL)
		assert_eq(reveal.payload.cards[0].halves[0].rank, 1)
		assert_eq(reveal.payload.cards[0].halves[0].suit, GameTypes.Suit.SEA)
		var encoded := JSON.stringify(reveal.payload.cards)
		assert_false(encoded.contains("copy_id"))
		assert_false(encoded.contains("base_context"))
		assert_false(encoded.contains("joker_choices"))


func test_reconnect_owner_receives_modified_values_without_public_target_history() -> void:
	var state := MatchState.create(_config(), 122)
	state.phase = GameTypes.Phase.HAND_PLAY
	var owner_player = state.players[&"one"]
	var card = owner_player.hand[0]
	var half = card.second if card.first.is_joker() else card.first
	half.apply_overrides(GameTypes.Context.FALL, 10, GameTypes.Suit.SEA)
	owner_player.pending_manipulation = {
		"copy_id": owner_player.ability_hand[0].copy_id,
	}
	owner_player.completed_manipulation_ids.assign([&"low_roll"])
	var controller := MatchController.new(state)
	var transport := FakePeerTransport.new()
	var host = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR)
	host.send_snapshot("peer-one")
	host.send_snapshot("peer-two")
	host.send_snapshot("peer-watch")

	var owner_snapshot: Dictionary = _latest_snapshot(transport, "peer-one")
	var opponent_snapshot: Dictionary = _latest_snapshot(transport, "peer-two")
	var spectator_snapshot: Dictionary = _latest_snapshot(transport, "peer-watch")
	var secret_card_id := str(card.card_id)
	assert_eq(owner_snapshot.private_hand[0].first.effective_context if half == card.first else owner_snapshot.private_hand[0].second.effective_context, GameTypes.Context.FALL)
	assert_eq(owner_snapshot.private_staging.completed_manipulation_ids, ["low_roll"])
	assert_false(JSON.stringify(owner_snapshot).contains("choices"))
	assert_false(JSON.stringify(owner_snapshot).contains("random_roll"))
	assert_false(JSON.stringify(opponent_snapshot).contains(secret_card_id))
	assert_false(JSON.stringify(spectator_snapshot).contains(secret_card_id))
	assert_false(opponent_snapshot.has("completed_manipulation_ids"))
	assert_false(spectator_snapshot.has("private_staging"))


func test_pen_layer_is_owned_by_sender_and_syncs_after_connection() -> void:
	var controller := MatchController.new(MatchState.create(_config(), 85))
	controller.begin_match(_now())
	var transport := FakePeerTransport.new()
	var host: HostNetworkSession = _host(controller, transport)
	host.register_peer("peer-one", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-two", &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.register_peer("peer-watch", &"watcher", GameTypes.RecipientRole.SPECTATOR)
	var ink := TableInk.encode(PackedVector2Array([Vector2(0.1, 0.2), Vector2(0.3, 0.4)]))
	var expected := {"ink": ink, "player_id": "one", "seat_index": 0}
	var request := GameProtocol.encode(_envelope("view_update", "pen", "one", {"pen_layer": {"ink": ink}}))
	var updates := []
	host.pen_layer_changed.connect(func(layer: Dictionary): updates.append(layer))
	transport.inject_message("peer-watch", request)
	transport.inject_message("peer-two", request)
	transport.inject_message("peer-one", GameProtocol.encode(_envelope(
		"view_update", "forged", "one", {"pen_layer": {"ink": ink, "player_id": "two"}}
	)))
	assert_eq(updates, [])
	transport.inject_message("peer-one", request)
	host.poll()
	assert_eq(updates, [expected])
	assert_eq(_decoded_for(transport, "peer-one"), [], "The painter already has the local layer.")
	for peer in ["peer-two", "peer-watch"]:
		var messages := _decoded_for(transport, peer)
		assert_eq(messages.size(), 1)
		if not messages.is_empty():
			assert_eq(messages[0].payload.get("pen_layer_changed"), expected)

	transport.clear_sent()
	host.unregister_peer("peer-one")
	host.register_peer("peer-one-again", &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	host.poll()
	var restored := _decoded_for(transport, "peer-one-again")
	assert_eq(restored.size(), 1)
	if not restored.is_empty():
		assert_eq(restored[0].payload.get("pen_layer_changed"), expected)
	var client_transport := FakePeerTransport.new()
	var client := ClientNetworkSession.new(client_transport, "host", "match-1", &"one")
	var received := []
	client.pen_layer_changed.connect(func(layer: Dictionary): received.append(layer))
	client_transport.inject_message("host", transport.sent[0].bytes)
	assert_eq(received, [expected])

	host.set_pen_layer(&"two", {"ink": ink})
	host.set_pen_layer(&"two", {"ink": ""})
	assert_true(host._pen_layers.has(&"two"), "Rapid updates are coalesced at a bounded rate.")
	_now_msec += TableInk.UPDATE_INTERVAL_MSEC
	host.poll()
	assert_true(host._pen_layers.has(&"one"), "Clearing one layer keeps the other layer.")
	assert_false(host._pen_layers.has(&"two"))
	client.close()
	host.close()


func test_pen_transport_retries_only_the_latest_local_drawing() -> void:
	var transport := FakePeerTransport.new()
	var client := ClientNetworkSession.new(transport, "host", "match-1", &"one")
	assert_eq(client.send_pen_layer({"ink": "not-base64"}), ERR_INVALID_DATA)
	assert_eq(client.send_pen_layer({"ink": "A".repeat(TableInk.MAX_ENCODED_SIZE + 4)}), ERR_INVALID_DATA)
	var ink := TableInk.encode(PackedVector2Array([Vector2.ZERO, Vector2.ONE]))
	transport.send_error = ERR_BUSY
	assert_eq(client.send_pen_layer({"ink": ink}), ERR_BUSY)
	assert_eq(client.send_pen_layer({"ink": ""}), ERR_BUSY)
	assert_true(transport.sent.is_empty())
	transport.send_error = OK
	client.poll()
	assert_eq(_decoded_for(transport, "host").map(func(message): return message.payload), [{"pen_layer": {"ink": ""}}])
	client.close()


func _host(controller, transport: FakePeerTransport):
	return HostNetworkSession.new(
		controller, transport, "match-1", &"host", Callable(self, "_now")
	)


func _config() -> MatchConfig:
	var timers := {
		GameTypes.Phase.START: 5000,
		GameTypes.Phase.MAIN_1: 5000,
		GameTypes.Phase.HAND_PLAY: 5000,
		GameTypes.Phase.MAIN_2: 5000,
		GameTypes.Phase.END: 2000,
	}
	var abilities: Array[AbilityDefinition] = []
	for index in range(20):
		abilities.append(AbilityDefinition.new(
			StringName("ability-%d" % index), AbilityDefinition.Timing.HAND_SHAPE,
			[], &"fixture"
		))
	return MatchConfig.new(
		[&"one", &"two"], [&"watcher"], GameTypes.VictoryMode.SCORE_RACE, 10,
		GameTypes.InformationVisibility.PUBLIC, timers, 1000, 5000, 30000, abilities,
		[NormalHandDefinition.new(
			&"high_card", 1, 1, &"high_card", Rational.new(1, 1)
		)], []
	)


func _command_envelope(
	message_id: String, sender_id: String, command_id: String, kind: String, payload: Dictionary
) -> Dictionary:
	return _envelope("command", message_id, sender_id, {
		"command_id": command_id,
		"player_id": sender_id,
		"kind": kind,
		"payload": payload,
	})


func _event_envelope(sequence: int, kind: String) -> Dictionary:
	return _envelope("event_batch", "event-%d" % sequence, "host", {
		"sequence": sequence, "events": [{"kind": kind, "payload": {}}],
	})


func _encode_tomato_request(message_id: String, player_id: String, payload: Dictionary) -> PackedByteArray:
	return GameProtocol.encode(_envelope("view_update", message_id, player_id, {"tomato_throw": payload}))


func _envelope(
	kind: String, message_id: String, sender_id: String, payload: Dictionary
) -> Dictionary:
	return {
		"v": 1, "kind": kind, "message_id": message_id,
		"match_id": "match-1", "sender_id": sender_id, "payload": payload,
	}


func _decoded_for(transport: FakePeerTransport, peer_id: String) -> Array:
	var result: Array = []
	for entry in transport.sent:
		if entry.peer_id == peer_id:
			var decoded = GameProtocol.decode(entry.bytes)
			assert_true(decoded.ok)
			if decoded.ok:
				result.append(decoded.envelope)
	return result


func _latest_snapshot(transport: FakePeerTransport, peer_id: String) -> Dictionary:
	var messages := _decoded_for(transport, peer_id)
	for index in range(messages.size() - 1, -1, -1):
		if messages[index].kind == "snapshot":
			return messages[index].payload.state
	return {}


func _event_kinds(transport: FakePeerTransport, peer_id: String) -> Array:
	var messages := _decoded_for(transport, peer_id)
	return messages[0]["payload"]["events"].map(func(event): return event["kind"])


func _network_event(
	transport: FakePeerTransport,
	peer_id: String,
	kind: String,
	player_id: String
) -> Dictionary:
	for message: Dictionary in _decoded_for(transport, peer_id):
		if message.kind != "event_batch":
			continue
		for event: Dictionary in message.payload.events:
			if event.kind == kind and event.payload.get("player_id") == player_id:
				return event
	return {}


func _now() -> int:
	return _now_msec
