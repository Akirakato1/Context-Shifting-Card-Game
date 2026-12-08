extends "res://tests/test_case.gd"

const Library := preload("res://src/view/replay/replay_library.gd")
const Playback := preload("res://src/view/replay/replay_playback.gd")
const Recorder := preload("res://src/view/replay/replay_recorder.gd")
const Session := preload("res://src/view/app/runtime_game_session.gd")
const Transfer := preload("res://src/network/replay_transfer.gd")
const Types := preload("res://src/core/common/game_types.gd")
const Projector := preload("res://src/core/match/snapshot_projector.gd")
const Viewer := preload("res://src/view/replay/replay_viewer.tscn")
const MatchScene := preload("res://src/view/match/match_screen.tscn")
const AbilityCatalog := preload("res://src/core/abilities/ability_catalog.gd")
const SpectatorView := preload("res://src/core/match/spectator_view.gd")


func test_practice_saves_only_at_completion_and_recovers_every_seat() -> void:
	var library := _library()
	var runtime := Session.new()
	runtime._replay_library = library
	assert_eq(runtime.start_practice(), OK)
	assert_eq(runtime.start_match(), OK)
	var state: MatchState = runtime._controller.state
	assert_true(library.entries("match").is_empty())
	var live := Projector.for_recipient(state, &"host", Types.RecipientRole.ACTIVE_PLAYER)
	assert_false(live.players[1].has("spectator_hand"))
	state.match_complete = true
	runtime._publish_authority(runtime._controller._complete_end(100))
	runtime._publish_authority([])
	var rows := library.entries("match")
	assert_eq(rows.size(), 1)
	if not rows.is_empty():
		var record := library.load_match(rows[0].id)
		var player := Playback.new()
		player.load_record(record)
		var model := player.model("host")
		assert_eq(model.local_role, "spectator")
		assert_eq(model.players.size(), 4)
		for seat: Dictionary in model.players:
			assert_eq(seat.spectator_hand.size(), 6)
			assert_false(seat.has("private_connection"))
		var viewer := Viewer.instantiate()
		Engine.get_main_loop().root.add_child(viewer)
		viewer._library = library
		viewer.render({"replay_id": rows[0].id})
		await Engine.get_main_loop().process_frame
		assert_eq(viewer._viewport.size, Vector2i(1920, 1080))
		assert_eq(viewer._match.size, Vector2(1920, 1080))
		assert_eq(viewer._match.replay_viewpoint(), "host")
		var opponent := str(model.players[1].player_id)
		viewer._match._select_spectator_player(opponent)
		assert_eq(viewer._match.replay_viewpoint(), opponent)
		viewer.queue_free()
		await Engine.get_main_loop().process_frame
		assert_eq(player.apply_next()[1], "state")
		assert_true(player.state.match_complete)
	runtime.close()
	_clear(library)


func test_replay_retains_views_and_restores_pen_layers_when_seeking() -> void:
	var recorder := Recorder.new()
	recorder.record_state({"phase": Types.Phase.MAIN_1, "round_number": 1}, [], 0)
	recorder.record_view("host", {"focus": "buff", "phase": Types.Phase.MAIN_1, "round_number": 1}, 100)
	recorder.record_widget("pen", {"player_id": "host", "ink": "sample"}, 120)
	recorder.record_state({"phase": Types.Phase.START, "round_number": 2}, [], 250)
	recorder.record_state({"phase": Types.Phase.COMPLETE, "round_number": 2, "match_complete": true}, [], 500)
	var playback := Playback.new()
	playback.load_record(Library.decode(Library.encode(recorder.finish("host"))))
	assert_eq(playback.positions, {1: 0, 2: 3})
	assert_eq(playback.end_of_round(1), 2)
	playback.apply_next()
	assert_eq(playback.model("host").spectator_views.host.focus, "buff")
	playback.seek(3)
	assert_true(playback.model("host").spectator_views.is_empty())
	assert_eq(playback.pen_layers.host.ink, "sample")
	playback.seek(0)
	assert_true(playback.pen_layers.is_empty())


func test_replay_follows_ability_drawer_focus_and_target_selections() -> void:
	var recorder := Recorder.new()
	var runtime := Session.new()
	assert_eq(runtime.start_practice(), OK)
	assert_eq(runtime.start_match(), OK)
	var state: MatchState = runtime._controller.state
	state.phase = Types.Phase.HAND_PLAY
	var player := state.players[&"host"] as PlayerState
	var ability: AbilityState = player.ability_hand[0]
	for definition in AbilityCatalog.manipulation_designs():
		if definition.id == &"suit_imprint":
			ability.definition = definition
	var card := player.hand[0] as FullCardState
	var snapshot := Projector.for_replay(state)
	var catalog := AbilityCatalog.public_catalog(AbilityCatalog.provisional_deck_recipe())
	snapshot["ability_catalog"] = catalog
	snapshot["recording"] = true
	var live := MatchScene.instantiate() as MatchScreen
	var watched := MatchScene.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(live)
	Engine.get_main_loop().root.add_child(watched)
	var live_model := Projector.for_recipient(state, &"host", Types.RecipientRole.ACTIVE_PLAYER)
	live_model["ability_catalog"] = catalog
	live.render(live_model)
	var tray := live.get_node("AbilityPanel") as AbilityPanel
	var watched_tray := watched.get_node("AbilityPanel") as AbilityPanel
	var overlay := live.get_node("TargetingOverlay") as TargetingOverlay
	var watched_overlay := watched.get_node("TargetingOverlay") as TargetingOverlay
	var payloads: Array[Dictionary] = []
	var submitted_targets: Array[Dictionary] = []
	live.view_update_requested.connect(func(view: Dictionary): payloads.append(view))
	live.intent_requested.connect(func(kind: StringName, _payload: Dictionary):
		if kind == &"commit_manipulation":
			submitted_targets.append(payloads.back().get("target_selection", {}))
	)
	recorder.record_state(snapshot, [], 0)
	live._publish_view_changes()
	tray._on_toggle_pressed()
	tray._set_focused_id(ability.copy_id)
	live._on_ability_activated(ability.copy_id, live_model.ability_catalog.suit_imprint)
	overlay.select_value(str(card.card_id))
	overlay.select_value(Types.Suit.MOUNTAIN)
	assert_eq(submitted_targets.size(), 1)
	if not submitted_targets.is_empty():
		assert_eq(submitted_targets[0].get("choices", {}), {"cards": [str(card.card_id)], "suit": [Types.Suit.MOUNTAIN]})
	var invalid := SpectatorView.from_player(state, &"host", {
		"phase": Types.Phase.HAND_PLAY, "round_number": state.round_number,
		"focus": str(ability.copy_id), "tray_open": "true", "targeting": true,
		"target_selection": {"step": 1, "choices": {"cards": ["foreign-card"], "suit": [99]}},
	})
	assert_false(invalid.has("tray_open"))
	assert_eq(invalid.get("target_selection", {}), {"step": 1, "choices": {}})
	live._clear_active_ability()
	tray._on_toggle_pressed()
	for payload in payloads:
		recorder.record_view("host", SpectatorView.from_player(state, &"host", payload), 100)
	recorder.record_state({"phase": Types.Phase.COMPLETE, "round_number": 1, "match_complete": true}, [], 500)
	var playback := Playback.new()
	playback.load_record(recorder.finish("host"))
	watched.render(playback.model("host"))
	var id := SpectatorView.view_id(ability.copy_id)
	var observed := {"open": false, "prime": false, "target": false, "suit": false, "close": false}
	while not playback.at_end():
		var entry := playback.apply_next()
		if entry[1] != "view":
			continue
		var layout: Dictionary = entry[2].layout
		watched.update_spectator_views({"host": layout})
		assert_eq(watched_tray.open_drawer_rect().has_area(), layout.get("tray_open", false))
		observed.open = observed.open or bool(layout.get("tray_open", false))
		observed.prime = observed.prime or (layout.focus == id and not layout.targeting)
		if layout.targeting:
			assert_true(watched_overlay.visible)
			var choices: Dictionary = layout.get("target_selection", {}).get("choices", {})
			if choices.has("cards"):
				assert_eq(choices.cards, [SpectatorView.view_id(card.card_id)])
				observed.target = true
			if choices.has("suit"):
				assert_eq(watched_overlay.selected_values(), [Types.Suit.MOUNTAIN])
				observed.suit = true
		observed.close = observed.close or (observed.open and not bool(layout.get("tray_open", false)))
	assert_eq(observed, {"open": true, "prime": true, "target": true, "suit": true, "close": true})
	assert_eq(playback.model("host").spectator_views.host, {
		"phase": Types.Phase.COMPLETE, "round_number": 1, "tray_open": false,
		"revision": playback.model("host").spectator_views.host.revision,
	})
	live.queue_free()
	watched.queue_free()
	runtime.close()
	await Engine.get_main_loop().process_frame


func test_library_preserves_favorites_and_trims_to_ten_unstarred_matches() -> void:
	var library := _library()
	var id := ""
	for index: int in range(13):
		var recorder := Recorder.new()
		recorder.record_state({"phase": Types.Phase.COMPLETE, "round_number": 1, "match_complete": true}, [], index)
		var record := recorder.finish("host")
		record.header.created = index
		assert_eq(library.save_match(Library.encode(record), "host"), OK)
		if index == 0:
			id = record.header.id
			assert_eq(library.favorite("match", id, true), OK)
	var rows := library.entries("match")
	assert_eq(rows.size(), 11)
	assert_eq(rows.back().id, id)
	assert_eq(rows[0].created, 12.0)
	assert_eq(library.favorite("match", id, false), OK)
	assert_eq(library.entries("match").size(), 10)
	assert_true(library.load_match(id).is_empty())
	_clear(library)


func test_replay_transfer_rejects_out_of_order_data_and_round_trips_bounded_chunks() -> void:
	var receiver := Transfer.new()
	var id := Library.new_id()
	var payload := Crypto.new().generate_random_bytes(Transfer.CHUNK_BYTES + 200)
	var last := Transfer.chunk(id, payload, Transfer.CHUNK_BYTES)
	assert_true(receiver.accept(last).is_empty())
	assert_false(receiver.active())
	var initial := Transfer.chunk(id, payload, 0)
	assert_true(receiver.accept(initial).is_empty())
	assert_true(receiver.active())
	assert_eq(receiver.accept(last), payload)
	assert_false(receiver.active())
	assert_true(Library.decode(payload).is_empty())


func test_replay_allows_fast_bot_ability_sequences_time_to_animate() -> void:
	var recorder := Recorder.new()
	recorder.record_state({"phase": Types.Phase.MAIN_1, "round_number": 1}, [
		{"kind": "field_played"}, {"kind": "sabotage_resolved"},
	], 100)
	recorder.record_state({"phase": Types.Phase.COMPLETE, "round_number": 1, "match_complete": true}, [], 110)
	var playback := Playback.new()
	playback.load_record(recorder.finish("host"))
	assert_true(playback.next_delay() >= 4.2)


func test_replay_keeps_the_scored_end_when_live_play_skips_the_phase() -> void:
	var library := _library()
	var runtime := Session.new()
	runtime._replay_library = library
	assert_eq(runtime.start_practice(), OK)
	assert_eq(runtime.start_match(), OK)
	var state: MatchState = runtime._controller.state
	for id: StringName in state.seat_order:
		state.players[id].ability_hand.resize(2)
	state.phase = Types.Phase.MAIN_2
	runtime._publish_authority(runtime._controller._begin_end(250))
	assert_eq(state.phase, Types.Phase.START)
	assert_eq(state.round_number, 2)
	state.match_complete = true
	runtime._publish_authority(runtime._controller._complete_end(350))
	var rows := library.entries("match")
	assert_eq(rows.size(), 1)
	if not rows.is_empty():
		var playback := Playback.new()
		playback.load_record(library.load_match(rows[0].id))
		playback.seek(playback.end_of_round(1))
		assert_eq(playback.state.phase, Types.Phase.END)
		assert_eq(playback.state.round_number, 1)
	runtime.close()
	_clear(library)


func _library() -> Library:
	return Library.new("user://replay-tests/" + Library.new_id())


func _clear(library: Library) -> void:
	for row: Dictionary in library.entries("match"):
		library.remove("match", str(row.id))
