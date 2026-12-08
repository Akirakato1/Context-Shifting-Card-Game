class_name HostNetworkSession
extends RefCounted

signal authoritative_state_changed(events: Array)
signal player_view_recorded(player_id: String, view: Dictionary)
signal tomato_thrown(payload: Dictionary)
signal piano_note_changed(payload: Dictionary)
signal pen_layer_changed(payload: Dictionary)

const GameTypes = preload("res://src/core/common/game_types.gd")
const GameCommand = preload("res://src/core/commands/game_command.gd")
const CommandKinds = preload("res://src/core/commands/command_kinds.gd")
const DomainEvent = preload("res://src/core/events/domain_event.gd")
const EventKinds = preload("res://src/core/events/event_kinds.gd")
const GameProtocol = preload("res://src/network/game_protocol.gd")
const SnapshotProjector = preload("res://src/core/match/snapshot_projector.gd")
const PeerTransport = preload("res://src/network/peer_transport.gd")
const NetworkDiagnostics = preload("res://src/network/network_diagnostics.gd")
const SpectatorView := preload("res://src/core/match/spectator_view.gd")
const TableInk := preload("res://src/core/match/table_ink.gd")
const ReplayTransfer := preload("res://src/network/replay_transfer.gd")

const MAX_QUEUED_MESSAGES := 32
const DEFAULT_HEARTBEAT_INTERVAL_MSEC := 2000
const DEFAULT_HEARTBEAT_TIMEOUT_MSEC := 6000
const PIANO_PRESS_INTERVAL_MSEC := 40

var _controller: Variant
var _transport: PeerTransport
var _match_id: String
var _host_id: StringName
var _now: Callable
var _peers := {}
var _player_response_cache := {}
var _recipient_sequences := {}
var _outbound_queues := {}
var _next_message_id := 1
var _next_join_command_id := 1
var _next_reconnect_command_id := 1
var _snapshot_catalogs: Dictionary = {}
var _snapshot_catalog_revision := 0
var _heartbeat_interval_msec: int
var _heartbeat_timeout_msec: int
var _token_provider: Callable
var _snapshot_decorator: Callable
var _live_views := {}
var _queued_views := {}
var _view_revision := 0
var _piano_notes: Dictionary[StringName, int] = {}
var _last_piano_press: Dictionary[StringName, int] = {}
var _pending_piano_presses: Dictionary[StringName, int] = {}
var _queued_piano_notes: Dictionary[String, Dictionary] = {}
var _pen_layers: Dictionary[StringName, Dictionary] = {}
var _last_pen_update: Dictionary[StringName, int] = {}
var _pending_pen_layers: Dictionary[StringName, String] = {}
var _queued_pen_layers: Dictionary[String, Dictionary] = {}
var _replay_uploads: Dictionary = {}
var _next_replay_send_msec := 0


func _init(
	controller: Variant,
	transport: PeerTransport,
	match_id: String,
	host_id: StringName,
	now: Callable = Callable(),
	heartbeat_interval_msec: int = DEFAULT_HEARTBEAT_INTERVAL_MSEC,
	heartbeat_timeout_msec: int = DEFAULT_HEARTBEAT_TIMEOUT_MSEC,
	token_provider: Callable = Callable(),
	snapshot_decorator: Callable = Callable()
) -> void:
	_controller = controller
	_transport = transport
	_match_id = match_id
	_host_id = host_id
	_now = now
	_heartbeat_interval_msec = maxi(1, heartbeat_interval_msec)
	_heartbeat_timeout_msec = maxi(_heartbeat_interval_msec + 1, heartbeat_timeout_msec)
	_token_provider = token_provider
	_snapshot_decorator = snapshot_decorator
	_transport.message_received.connect(_on_message_received)
	_transport.peer_disconnected.connect(_on_peer_disconnected)


func register_peer(peer_id: String, player_id: StringName, role: int) -> Error:
	if peer_id.is_empty() or player_id.is_empty():
		return ERR_INVALID_PARAMETER
	if role not in [
		GameTypes.RecipientRole.ACTIVE_PLAYER,
		GameTypes.RecipientRole.PENDING_PLAYER,
		GameTypes.RecipientRole.SPECTATOR,
	]:
		return ERR_INVALID_PARAMETER
	if _peers.has(peer_id):
		var existing: Dictionary = _peers[peer_id]
		if existing["player_id"] != player_id or existing["role"] != role:
			return ERR_ALREADY_IN_USE
		return ERR_ALREADY_EXISTS
	var now_msec := _now_msec()
	_peers[peer_id] = {
		"player_id": player_id,
		"role": role,
		"last_seen_msec": now_msec,
		"last_heartbeat_msec": now_msec,
	}
	if role == GameTypes.RecipientRole.ACTIVE_PLAYER:
		_ensure_reconnect_token(player_id)
	if not _player_response_cache.has(player_id):
		_player_response_cache[player_id] = {}
	if not _recipient_sequences.has(player_id):
		_recipient_sequences[player_id] = 0
	_outbound_queues[peer_id] = []
	if not _piano_notes.is_empty():
		var notes := {}
		for source_id: StringName in _piano_notes:
			notes[source_id] = _piano_note_bytes(source_id, _piano_notes[source_id], true)
		_queued_piano_notes[peer_id] = notes
	if not _pen_layers.is_empty():
		_queued_pen_layers[peer_id] = _pen_layers.duplicate()
	return OK


func has_peer(peer_id: String) -> bool:
	return _peers.has(peer_id)


func reconnect_peer(peer_id: String, player_id: StringName, token: String) -> Dictionary:
	if peer_id.is_empty() or player_id.is_empty() or token.is_empty():
		return {"accepted": false, "error_code": "malformed_reconnect"}
	if _peers.has(peer_id):
		return {"accepted": false, "error_code": "peer_already_admitted"}
	var command := GameCommand.new(
		StringName("network-reconnect-%d" % _next_reconnect_command_id),
		player_id,
		CommandKinds.RECONNECT,
		{"token": token}
	)
	_next_reconnect_command_id += 1
	var result = _controller.submit(command, _now_msec())
	if not result.accepted:
		return {"accepted": false, "error_code": str(result.error_code)}
	for existing_peer_id_variant in _peers.keys():
		var existing_peer_id := String(existing_peer_id_variant)
		if _peers[existing_peer_id]["player_id"] == player_id:
			unregister_peer(existing_peer_id)
	if register_peer(peer_id, player_id, GameTypes.RecipientRole.ACTIVE_PLAYER) != OK:
		return {"accepted": false, "error_code": "peer_registration_failed"}
	publish_state_change(result.events)
	return {"accepted": true, "error_code": ""}


func admit_peer(peer_id: String, player_id: StringName, requested_role: String) -> Dictionary:
	if requested_role not in ["active", "spectator"]:
		return {"accepted": false, "error_code": "invalid_role"}
	if _peers.has(peer_id):
		var existing: Dictionary = _peers[peer_id]
		if existing["player_id"] != player_id or (
			(requested_role == "spectator") != (
				existing["role"] == GameTypes.RecipientRole.SPECTATOR
			)
		):
			return {"accepted": false, "error_code": "role_change_not_allowed"}
		return {"accepted": false, "error_code": "peer_already_admitted"}

	var command_kind := (
		CommandKinds.JOIN_ACTIVE if requested_role == "active"
		else CommandKinds.JOIN_SPECTATOR
	)
	var command := GameCommand.new(
		StringName("network-join-%d" % _next_join_command_id), player_id, command_kind
	)
	_next_join_command_id += 1
	var result = _controller.submit(command, _now_msec())
	if not result.accepted:
		return {"accepted": false, "error_code": str(result.error_code)}

	var network_role := GameTypes.RecipientRole.SPECTATOR
	if requested_role == "active":
		var admitted_player = _controller.state.players[player_id]
		network_role = (
			GameTypes.RecipientRole.PENDING_PLAYER if admitted_player.pending
			else GameTypes.RecipientRole.ACTIVE_PLAYER
		)
	if register_peer(peer_id, player_id, network_role) != OK:
		return {"accepted": false, "error_code": "peer_registration_failed"}
	publish_state_change([DomainEvent.new(
		&"participant_joined",
		{"player_id": str(player_id), "role": requested_role},
		&"public"
	)])
	return {"accepted": true, "error_code": ""}


func unregister_peer(peer_id: String) -> void:
	var registration: Dictionary = _peers.get(peer_id, {})
	_peers.erase(peer_id)
	_outbound_queues.erase(peer_id)
	_queued_views.erase(peer_id)
	_queued_piano_notes.erase(peer_id)
	_queued_pen_layers.erase(peer_id)
	if not registration.is_empty():
		_pending_piano_presses.erase(registration.player_id)
		_release_piano_note(registration.player_id)
		_last_piano_press.erase(registration.player_id)
		_pending_pen_layers.erase(registration.player_id)
		_last_pen_update.erase(registration.player_id)


func publish_events(events: Array) -> void:
	if events.is_empty():
		return
	var peer_ids: Array = _peers.keys()
	for peer_id_variant in peer_ids:
		var peer_id := String(peer_id_variant)
		if not _peers.has(peer_id):
			continue
		var registration: Dictionary = _peers[peer_id]
		var projected := DomainEvent.for_recipient(
			events, registration["player_id"], registration["role"],
			SpectatorView.can_watch(_controller.state, registration["player_id"])
		)
		if projected.is_empty():
			continue
		_serialize_replenishment_events(projected)
		var recipient_id: StringName = registration["player_id"]
		_recipient_sequences[recipient_id] = int(_recipient_sequences[recipient_id]) + 1
		_send_envelope(peer_id, _envelope("event_batch", {
			"sequence": _recipient_sequences[recipient_id],
			"events": projected,
		}))


func publish_state_change(events: Array = []) -> void:
	if not _controller.state.config.match_started:
		_pen_layers.clear()
		_pending_pen_layers.clear()
		_last_pen_update.clear()
		_queued_pen_layers.clear()
	else:
		for player_id: StringName in _pen_layers.keys():
			var player: PlayerState = _controller.state.players.get(player_id)
			if player == null or not player.active:
				var saved: Dictionary = _pen_layers[player_id]
				_pen_layers.erase(player_id)
				_last_pen_update.erase(player_id)
				_broadcast_pen_layer({"player_id": str(player_id), "seat_index": saved.seat_index, "ink": ""})
	for player_id: StringName in _pending_piano_presses.keys():
		if not _controller.can_use_match_widget(player_id):
			_pending_piano_presses.erase(player_id)
	for player_id: StringName in _piano_notes.keys():
		if not _controller.can_use_match_widget(player_id):
			_release_piano_note(player_id)
	var published_events := events + _sync_pending_activations()
	publish_events(published_events)
	_broadcast_snapshots()
	authoritative_state_changed.emit(published_events)


func throw_tomato(player_id: StringName, payload: Dictionary) -> void:
	var event: Dictionary = _controller.prepare_tomato_throw(player_id, payload)
	if event.is_empty():
		return
	# Older clients treat the empty spectator view update as a no-op.
	var bytes := GameProtocol.encode(_envelope("view_update", {"views": {}, "tomato_thrown": event}))
	if bytes.is_empty() or bytes.size() > GameProtocol.MAX_TOMATO_BYTES:
		return
	# Cosmetic traffic can be dropped while the game channel catches up.
	for peer_id: String in _peers.keys():
		if _outbound_queues.get(peer_id, []).is_empty():
			_transport.send(peer_id, bytes)
	tomato_thrown.emit(event)


func set_piano_note(player_id: StringName, payload: Dictionary) -> void:
	if not GameProtocol.valid_piano_note(payload):
		return
	var note: int = payload.note
	var held: int = _piano_notes.get(player_id, -1)
	if not payload.pressed:
		if _pending_piano_presses.get(player_id, -1) == note:
			_pending_piano_presses.erase(player_id)
		if held == note:
			_release_piano_note(player_id)
		return
	if not _controller.can_use_match_widget(player_id) or held == note:
		return
	_release_piano_note(player_id)
	# Retain the latest held key even when the sweep moves faster than the room can broadcast.
	_pending_piano_presses[player_id] = note
	_try_broadcast_piano_press(player_id, _now_msec())


func _try_broadcast_piano_press(player_id: StringName, now_msec: int) -> void:
	if now_msec - int(_last_piano_press.get(player_id, -PIANO_PRESS_INTERVAL_MSEC)) < PIANO_PRESS_INTERVAL_MSEC:
		return
	var note := _pending_piano_presses[player_id]
	_pending_piano_presses.erase(player_id)
	_last_piano_press[player_id] = now_msec
	_piano_notes[player_id] = note
	_broadcast_piano_note(player_id, note, true)


func _release_piano_note(player_id: StringName) -> void:
	if not _piano_notes.has(player_id):
		return
	var note := _piano_notes[player_id]
	_piano_notes.erase(player_id)
	_broadcast_piano_note(player_id, note, false)


func _piano_note_bytes(player_id: StringName, note: int, pressed: bool) -> PackedByteArray:
	return GameProtocol.encode(_envelope("view_update", {
		"views": {}, "piano_note_changed": {"player_id": str(player_id), "note": note, "pressed": pressed},
	}))


func _broadcast_piano_note(player_id: StringName, note: int, pressed: bool) -> void:
	var bytes := _piano_note_bytes(player_id, note, pressed)
	if bytes.is_empty() or bytes.size() > GameProtocol.MAX_PIANO_BYTES:
		return
	for peer_id: String in _peers:
		var notes: Dictionary = _queued_piano_notes.get(peer_id, {})
		if not notes.is_empty() or not _outbound_queues[peer_id].is_empty() or _transport.send(peer_id, bytes) == ERR_BUSY:
			# Keep the latest held state when the ordered channel is backed up.
			notes[player_id] = bytes
			_queued_piano_notes[peer_id] = notes
	piano_note_changed.emit({"player_id": str(player_id), "note": note, "pressed": pressed})


func _flush_piano_notes() -> void:
	for peer_id: String in _queued_piano_notes.keys():
		if not _outbound_queues[peer_id].is_empty():
			continue
		var notes := _queued_piano_notes[peer_id]
		for player_id: StringName in notes.keys():
			if _transport.send(peer_id, notes[player_id]) == ERR_BUSY:
				break
			notes.erase(player_id)
		if notes.is_empty():
			_queued_piano_notes.erase(peer_id)


func set_pen_layer(player_id: StringName, payload: Dictionary) -> void:
	var ink: Variant = payload.get("ink")
	if (
		payload.size() != 1 or not ink is String or ink.length() > TableInk.MAX_ENCODED_SIZE
		or not _controller.can_use_match_widget(player_id)
	):
		return
	_pending_pen_layers[player_id] = ink
	_publish_pending_pen_layer(player_id, _now_msec())


func _publish_pending_pen_layer(player_id: StringName, now_msec: int) -> void:
	if now_msec - int(_last_pen_update.get(player_id, -TableInk.UPDATE_INTERVAL_MSEC)) < TableInk.UPDATE_INTERVAL_MSEC:
		return
	var ink: String = _pending_pen_layers[player_id]
	_pending_pen_layers.erase(player_id)
	_last_pen_update[player_id] = now_msec
	if not _controller.can_use_match_widget(player_id) or not TableInk.valid_encoding(ink):
		return
	var previous: Dictionary = _pen_layers.get(player_id, {})
	if previous.get("ink", "") == ink:
		return
	var seat: int = _controller.state.players[player_id].seat_index
	var payload := {"player_id": str(player_id), "seat_index": seat, "ink": ink}
	if ink.is_empty():
		_pen_layers.erase(player_id)
	else:
		_pen_layers[player_id] = payload
	_broadcast_pen_layer(payload)


func _broadcast_pen_layer(payload: Dictionary) -> void:
	var player_id := StringName(payload.player_id)
	for peer_id: String in _peers:
		var layers: Dictionary = _queued_pen_layers.get(peer_id, {})
		if _peers[peer_id].player_id == player_id:
			# A sender already sees its local drawing. Keep only join/reconnect sync.
			if layers.has(player_id):
				layers[player_id] = payload
			continue
		layers[player_id] = payload
		_queued_pen_layers[peer_id] = layers
	pen_layer_changed.emit(payload)


func _flush_pen_layers() -> void:
	for peer_id: String in _queued_pen_layers.keys():
		if not _outbound_queues[peer_id].is_empty():
			continue
		var layers: Dictionary = _queued_pen_layers[peer_id]
		if not layers.is_empty():
			# Reserve most of each browser receive window for authoritative match traffic.
			var player_id: StringName = layers.keys()[0]
			var bytes := GameProtocol.encode(_envelope("view_update", {"views": {}, "pen_layer_changed": layers[player_id]}))
			if _transport.send(peer_id, bytes) != ERR_BUSY:
				layers.erase(player_id)
		if layers.is_empty():
			_queued_pen_layers.erase(peer_id)


func send_snapshot(peer_id: String) -> Error:
	if not _peers.has(peer_id):
		return ERR_DOES_NOT_EXIST
	var registration: Dictionary = _peers[peer_id]
	var player_id: StringName = registration["player_id"]
	var snapshot := SnapshotProjector.for_recipient(
		_controller.state, player_id, registration["role"]
	)
	if registration["role"] == GameTypes.RecipientRole.SPECTATOR and SpectatorView.can_watch(_controller.state, player_id):
		snapshot["spectator_views"] = _current_views(_live_views)
	snapshot["lobby_settings"] = _controller.state.config.to_dict()
	snapshot["server_now_msec"] = _now_msec()
	snapshot["now_msec"] = snapshot["server_now_msec"]
	snapshot["victory_mode"] = _controller.state.config.victory_mode
	snapshot["victory_target"] = _controller.state.config.victory_target
	if _snapshot_decorator.is_valid():
		var decorated: Variant = _snapshot_decorator.call(
			snapshot.duplicate(true), player_id, registration["role"]
		)
		if decorated is Dictionary:
			snapshot = decorated
	_omit_acknowledged_catalogs(snapshot, registration)
	_serialize_replenishment_events(snapshot.get("public_history", []))
	return _send_envelope(peer_id, _envelope("snapshot", {
		"sequence": int(_recipient_sequences.get(player_id, 0)),
		"state": snapshot,
	}))


func _omit_acknowledged_catalogs(snapshot: Dictionary, registration: Dictionary) -> void:
	if not snapshot.has("ability_catalog"):
		return
	var settings: Dictionary = snapshot["lobby_settings"]
	var catalogs := {
		"abilities": snapshot["ability_catalog"],
		"normal_hands": settings["normal_definitions"],
		"context_hands": settings["context_definitions"],
	}
	if catalogs != _snapshot_catalogs:
		_snapshot_catalogs = catalogs
		_snapshot_catalog_revision += 1
	snapshot["catalog_revision"] = _snapshot_catalog_revision
	if registration.get("catalog_revision_ack", 0) == _snapshot_catalog_revision:
		snapshot.erase("ability_catalog")
		settings.erase("normal_definitions")
		settings.erase("context_definitions")


func deliver_completed_replay(id: String, bytes: PackedByteArray) -> void:
	if not _controller.state.match_complete or bytes.is_empty() or bytes.size() > ReplayTransfer.MAX_BYTES:
		return
	for peer_id: String in _peers:
		_replay_uploads[peer_id] = {"id": id, "data": bytes, "offset": 0}
	_send_replay_chunks(_now_msec())


func _send_replay_chunks(now: int) -> void:
	if _replay_uploads.is_empty() or now < _next_replay_send_msec:
		return
	_next_replay_send_msec = now + ReplayTransfer.SEND_INTERVAL_MSEC
	for peer_id: String in _replay_uploads.keys():
		if not _peers.has(peer_id):
			_replay_uploads.erase(peer_id)
			continue
		if not _outbound_queues.get(peer_id, []).is_empty():
			continue
		var upload: Dictionary = _replay_uploads[peer_id]
		var chunk := ReplayTransfer.chunk(upload.id, upload.data, upload.offset)
		var packet := GameProtocol.encode(_envelope("view_update", {"replay_chunk": chunk}))
		var result := _transport.send(peer_id, packet)
		if result == ERR_BUSY:
			continue
		upload.offset += ReplayTransfer.CHUNK_BYTES
		if result != OK or upload.offset >= upload.data.size():
			_replay_uploads.erase(peer_id)


func update_player_view(player_id: StringName, payload: Dictionary) -> void:
	var view := SpectatorView.from_player(_controller.state, player_id, payload)
	if view.is_empty():
		return
	var key := str(player_id)
	var previous: Dictionary = _live_views.get(key, {}).duplicate()
	previous.erase("revision")
	if view == previous:
		return
	_view_revision += 1
	view["revision"] = _view_revision
	_live_views[key] = view
	player_view_recorded.emit(key, view)
	for peer_id: String in _peers.keys():
		var registration: Dictionary = _peers[peer_id]
		if registration.role == GameTypes.RecipientRole.SPECTATOR and SpectatorView.can_watch(
			_controller.state, registration.player_id
		):
			if not _queued_views.has(peer_id):
				_queued_views[peer_id] = {}
			_queued_views[peer_id][key] = view


func _current_views(views: Dictionary) -> Dictionary:
	var result := {}
	for id: String in views:
		var player: PlayerState = _controller.state.players.get(StringName(id))
		if player != null and player.active and player.connected and SpectatorView.is_current(_controller.state, views[id]):
			result[id] = views[id]
	return result


func _flush_view_updates() -> void:
	for peer_id: String in _queued_views.keys():
		if not _peers.has(peer_id) or not _outbound_queues[peer_id].is_empty():
			continue
		var views := _current_views(_queued_views[peer_id])
		if views.is_empty():
			_queued_views.erase(peer_id)
			continue
		var bytes := GameProtocol.encode(_envelope("view_update", {"views": views}))
		var result := _transport.send(peer_id, bytes)
		if result != ERR_BUSY:
			_queued_views.erase(peer_id)


func poll() -> void:
	_transport.poll()
	var now_msec := _now_msec()
	var heartbeat_peer_ids: Array = _peers.keys()
	for peer_id_variant in heartbeat_peer_ids:
		var peer_id := String(peer_id_variant)
		if not _peers.has(peer_id):
			continue
		var registration: Dictionary = _peers[peer_id]
		if now_msec - int(registration["last_seen_msec"]) > _heartbeat_timeout_msec:
			_disconnect(peer_id, "heartbeat_timeout")
			continue
		if now_msec - int(registration["last_heartbeat_msec"]) >= _heartbeat_interval_msec:
			registration["last_heartbeat_msec"] = now_msec
			_send_envelope(peer_id, _envelope("heartbeat", {
				"timestamp_msec": now_msec,
			}))
	var peer_ids: Array = _outbound_queues.keys()
	for peer_id_variant in peer_ids:
		var peer_id := String(peer_id_variant)
		if not _peers.has(peer_id):
			continue
		var queue: Array = _outbound_queues[peer_id]
		while not queue.is_empty():
			var result := _transport.send(peer_id, queue[0])
			if result == ERR_BUSY:
				break
			if result != OK:
				_disconnect(peer_id, "transport_send_failed")
				break
			queue.pop_front()
	var controller_events: Array = _controller.tick(now_msec)
	if not controller_events.is_empty():
		publish_state_change(controller_events)
	for player_id: StringName in _pending_piano_presses.keys():
		if _controller.can_use_match_widget(player_id):
			_try_broadcast_piano_press(player_id, now_msec)
		else:
			_pending_piano_presses.erase(player_id)
	_flush_piano_notes()
	for player_id: StringName in _pending_pen_layers.keys():
		_publish_pending_pen_layer(player_id, now_msec)
	_flush_pen_layers()
	_flush_view_updates()
	_send_replay_chunks(now_msec)


func close() -> void:
	if _transport.message_received.is_connected(_on_message_received):
		_transport.message_received.disconnect(_on_message_received)
	if _transport.peer_disconnected.is_connected(_on_peer_disconnected):
		_transport.peer_disconnected.disconnect(_on_peer_disconnected)
	_peers.clear()
	_outbound_queues.clear()
	_live_views.clear()
	_queued_views.clear()
	_piano_notes.clear()
	_last_piano_press.clear()
	_pending_piano_presses.clear()
	_queued_piano_notes.clear()
	_pen_layers.clear()
	_last_pen_update.clear()
	_pending_pen_layers.clear()
	_queued_pen_layers.clear()


func _on_message_received(peer_id: String, bytes: PackedByteArray) -> void:
	if not _peers.has(peer_id):
		_handle_unregistered_message(peer_id, bytes)
		return
	var decoded = GameProtocol.decode(bytes)
	if not decoded.ok:
		_disconnect(peer_id, "invalid_protocol_message")
		return
	var envelope: Dictionary = decoded.envelope
	if envelope["match_id"] != _match_id:
		_disconnect(peer_id, "protocol_violation")
		return

	var registration: Dictionary = _peers[peer_id]
	var player_id: StringName = registration["player_id"]
	registration["last_seen_msec"] = _now_msec()
	if envelope["kind"] == "heartbeat_ack":
		if (
			envelope["sender_id"] != str(player_id)
			or typeof(envelope["payload"].get("timestamp_msec", null)) != TYPE_INT
		):
			_disconnect(peer_id, "protocol_violation")
		return
	if envelope["kind"] == "heartbeat":
		if (
			envelope["sender_id"] != str(player_id)
			or typeof(envelope["payload"].get("timestamp_msec", null)) != TYPE_INT
		):
			_disconnect(peer_id, "protocol_violation")
			return
		_send_envelope(peer_id, _envelope("heartbeat_ack", {
			"timestamp_msec": envelope["payload"]["timestamp_msec"],
		}))
		return
	if envelope["kind"] == "view_update":
		if envelope["sender_id"] != str(player_id):
			return
		var view_update: Dictionary = envelope["payload"]
		if view_update.has("catalog_revision_ack"):
			var revision: Variant = view_update["catalog_revision_ack"]
			if view_update.size() == 1 and revision is int and revision > 0 and revision == _snapshot_catalog_revision:
				registration["catalog_revision_ack"] = revision
			return
		if registration["role"] != GameTypes.RecipientRole.ACTIVE_PLAYER:
			return
		if view_update.has("tomato_throw") or view_update.has("tomato_thrown"):
			if (
				view_update.size() == 1 and view_update.get("tomato_throw") is Dictionary
				and bytes.size() <= GameProtocol.MAX_TOMATO_BYTES
			):
				throw_tomato(player_id, view_update["tomato_throw"])
		elif view_update.has("piano_note") or view_update.has("piano_note_changed"):
			if (
				view_update.size() == 1 and view_update.get("piano_note") is Dictionary
				and bytes.size() <= GameProtocol.MAX_PIANO_BYTES
			):
				set_piano_note(player_id, view_update["piano_note"])
		elif view_update.has("pen_layer") or view_update.has("pen_layer_changed"):
			if (
				view_update.size() == 1 and view_update.get("pen_layer") is Dictionary
				and bytes.size() <= GameProtocol.MAX_PEN_BYTES
			):
				set_pen_layer(player_id, view_update["pen_layer"])
		elif bytes.size() <= 8192:
			update_player_view(player_id, view_update)
		return
	if envelope["kind"] != "command":
		_disconnect(peer_id, "protocol_violation")
		return
	var response_cache: Dictionary = _player_response_cache[player_id]
	var message_id: String = envelope["message_id"]
	if response_cache.has(message_id):
		_enqueue_or_send(peer_id, response_cache[message_id])
		return

	var payload: Dictionary = envelope["payload"]
	if (
		envelope["sender_id"] != str(player_id)
		or payload.get("player_id", "") != str(player_id)
	):
		_send_command_result(peer_id, player_id, message_id, false, &"sender_mismatch")
		return
	if not _valid_command_payload(payload):
		_send_command_result(peer_id, player_id, message_id, false, &"malformed_command")
		return

	var kind := StringName(payload["kind"])
	var command_payload: Dictionary = payload["payload"]
	if kind == CommandKinds.SET_REPLENISHMENT_REQUEST and command_payload.get("request") is Dictionary:
		var wire_request: Dictionary = command_payload["request"]
		var request := {}
		for context_key: String in wire_request:
			var context := context_key.to_int()
			if (
				str(context) != context_key
				or context < GameTypes.Context.RISE or context > GameTypes.Context.FALL
			):
				_send_command_result(peer_id, player_id, message_id, false, &"unknown_context")
				return
			request[context] = wire_request[context_key]
		command_payload["request"] = request
	var command := GameCommand.new(
		StringName(payload["command_id"]), player_id, kind, command_payload
	)
	var result = _controller.submit(command, _now_msec())
	_send_command_result(
		peer_id, player_id, message_id, result.accepted, result.error_code
	)
	if result.accepted and kind != CommandKinds.UPDATE_HAND_DRAFT:
		publish_state_change(result.events)


func _handle_unregistered_message(peer_id: String, bytes: PackedByteArray) -> void:
	var decoded = GameProtocol.decode(bytes)
	if not decoded.ok:
		_disconnect(peer_id, "invalid_protocol_message")
		return
	var envelope: Dictionary = decoded.envelope
	if envelope["match_id"] != _match_id or envelope["kind"] != "command":
		_disconnect(peer_id, "unauthorized_peer")
		return
	var payload: Dictionary = envelope["payload"]
	var raw_player_id: Variant = payload.get("player_id", null)
	if (
		not _valid_command_payload(payload)
		or typeof(raw_player_id) != TYPE_STRING
		or String(raw_player_id).is_empty()
		or payload["kind"] != str(CommandKinds.RECONNECT)
		or envelope["sender_id"] != raw_player_id
		or typeof(payload["payload"].get("token", null)) != TYPE_STRING
	):
		_disconnect(peer_id, "unauthorized_peer")
		return
	var player_id := StringName(raw_player_id)
	var result := reconnect_peer(peer_id, player_id, payload["payload"]["token"])
	if not result.accepted:
		NetworkDiagnostics.log_event("host", "reconnect_rejected", result.error_code)
		_disconnect(peer_id, "reconnect_rejected:%s" % result.error_code)
		return
	NetworkDiagnostics.log_event("host", "reconnect_accepted")
	_send_command_result(peer_id, player_id, envelope["message_id"], true, &"")


func _send_command_result(
	peer_id: String,
	player_id: StringName,
	request_message_id: String,
	accepted: bool,
	error_code: StringName
) -> void:
	var envelope := _envelope("command_result", {
		"request_message_id": request_message_id,
		"accepted": accepted,
		"error_code": str(error_code),
	})
	var bytes := GameProtocol.encode(envelope)
	if bytes.is_empty():
		_disconnect(peer_id, "protocol_payload_too_large")
		return
	_player_response_cache[player_id][request_message_id] = bytes
	_enqueue_or_send(peer_id, bytes)


func _send_envelope(peer_id: String, envelope: Dictionary) -> Error:
	var bytes := GameProtocol.encode(envelope)
	if bytes.is_empty():
		_disconnect(peer_id, "protocol_payload_too_large")
		return ERR_INVALID_DATA
	return _enqueue_or_send(peer_id, bytes)


func _enqueue_or_send(peer_id: String, bytes: PackedByteArray) -> Error:
	if not _peers.has(peer_id):
		return ERR_DOES_NOT_EXIST
	var queue: Array = _outbound_queues[peer_id]
	if not queue.is_empty():
		return _append_to_queue(peer_id, queue, bytes)
	var result := _transport.send(peer_id, bytes)
	if result == OK:
		return OK
	if result == ERR_BUSY:
		return _append_to_queue(peer_id, queue, bytes)
	_disconnect(peer_id, "transport_send_failed")
	return result


func _append_to_queue(peer_id: String, queue: Array, bytes: PackedByteArray) -> Error:
	if queue.size() >= MAX_QUEUED_MESSAGES:
		_disconnect(peer_id, "outbound_backpressure")
		return ERR_OUT_OF_MEMORY
	queue.append(bytes)
	return OK


func _valid_command_payload(payload: Dictionary) -> bool:
	return (
		typeof(payload.get("command_id", null)) == TYPE_STRING
		and not String(payload["command_id"]).is_empty()
		and typeof(payload.get("kind", null)) == TYPE_STRING
		and not String(payload["kind"]).is_empty()
		and payload.get("payload", null) is Dictionary
	)


func _serialize_replenishment_events(events: Array) -> void:
	for event: Dictionary in events:
		if event.get("kind") != EventKinds.REPLENISHMENT_REQUESTS_REVEALED:
			continue
		var requests: Variant = event["payload"].get("requests")
		if not requests is Dictionary:
			continue
		for player_id in requests:
			var request: Dictionary = requests[player_id]
			var wire_request := {}
			for context in request:
				wire_request[str(context)] = request[context]
			requests[player_id] = wire_request


func _envelope(kind: String, payload: Dictionary) -> Dictionary:
	var message_id := "host-%d" % _next_message_id
	_next_message_id += 1
	return {
		"v": GameProtocol.VERSION,
		"kind": kind,
		"message_id": message_id,
		"match_id": _match_id,
		"sender_id": str(_host_id),
		"payload": payload,
	}


func _disconnect(peer_id: String, reason: String) -> void:
	_transport.disconnect_peer(peer_id, reason)
	if _peers.has(peer_id):
		_on_peer_disconnected(peer_id, reason)


func _on_peer_disconnected(peer_id: String, reason: String) -> void:
	if not _peers.has(peer_id):
		return
	var registration: Dictionary = _peers[peer_id]
	var player_id: StringName = registration["player_id"]
	var role: int = registration["role"]
	unregister_peer(peer_id)
	var events: Array = _controller.remove_transient_participant(player_id)
	var player: PlayerState = _controller.state.players.get(player_id)
	if not events.is_empty() or player == null or not player.active:
		_player_response_cache.erase(player_id)
		_recipient_sequences.erase(player_id)
		_live_views.erase(str(player_id))
		if not events.is_empty():
			publish_state_change(events)
		return
	if role != GameTypes.RecipientRole.ACTIVE_PLAYER or not player.connected:
		return
	_controller.notify_player_disconnected(player_id, _now_msec())
	publish_state_change([DomainEvent.new(
		&"player_disconnected",
		{
			"player_id": str(player_id),
			"reason": reason,
			"reconnect_deadline_msec": player.disconnect_deadline_msec,
		},
		&"public"
	)])


func _broadcast_snapshots() -> void:
	for peer_id_variant in _peers.keys():
		var peer_id := String(peer_id_variant)
		if _peers.has(peer_id):
			send_snapshot(peer_id)


func _sync_pending_activations() -> Array[DomainEvent]:
	var events: Array[DomainEvent] = []
	for peer_id in _peers:
		var registration: Dictionary = _peers[peer_id]
		if registration["role"] != GameTypes.RecipientRole.PENDING_PLAYER:
			continue
		var player_id: StringName = registration["player_id"]
		if not _controller.state.players.has(player_id):
			continue
		var player = _controller.state.players[player_id]
		if player.active and not player.pending:
			registration["role"] = GameTypes.RecipientRole.ACTIVE_PLAYER
			_ensure_reconnect_token(player_id)
			events.append(DomainEvent.new(
				&"player_activated", {"player_id": str(player_id)}, &"public"
			))
	return events


func _ensure_reconnect_token(player_id: StringName) -> void:
	if not _controller.state.players.has(player_id):
		return
	var player = _controller.state.players[player_id]
	if player.reconnect_token.is_empty():
		player.reconnect_token = _new_reconnect_token(player_id)


func _new_reconnect_token(player_id: StringName) -> String:
	if _token_provider.is_valid():
		var provided: Variant = _token_provider.call(player_id)
		if provided is String and not provided.is_empty():
			return provided
	var crypto := Crypto.new()
	return crypto.generate_random_bytes(32).hex_encode()


func _now_msec() -> int:
	return int(_now.call()) if _now.is_valid() else Time.get_ticks_msec()
