extends "res://tests/test_case.gd"

const RuntimeGameSession = preload("res://src/view/app/runtime_game_session.gd")
const AbilityCatalog = preload("res://src/core/abilities/ability_catalog.gd")
const GameTypes = preload("res://src/core/common/game_types.gd")
const FakePeerTransport = preload("res://tests/network/fake_peer_transport.gd")
const GameProtocol = preload("res://src/network/game_protocol.gd")
const AvatarCatalog = preload("res://src/view/common/avatar_catalog.gd")
const ReplayLibrary := preload("res://src/view/replay/replay_library.gd")
const PracticeHandHint := preload("res://src/view/app/practice_hand_hint.gd")


class RuntimeTransport extends FakePeerTransport:
	var hosted_url := ""
	var joined: Dictionary = {}
	var signaling_reconnects := 0
	var room_close_requests := 0
	var relay_fallback := false

	func host_room(signaling_url: String) -> Error:
		hosted_url = signaling_url
		return OK

	func reconnect_signaling() -> Error:
		signaling_reconnects += 1
		return OK

	func close_room() -> Error:
		room_close_requests += 1
		return OK

	func has_relay_fallback() -> bool:
		return relay_fallback

	func join_room(
		signaling_url: String,
		code: String,
		role: String,
		display_name: String = "Player",
		reconnect_player_id: String = ""
	) -> Error:
		joined = {
			"url": signaling_url, "code": code, "role": role,
			"display_name": display_name,
			"reconnect_player_id": reconnect_player_id,
		}
		return OK


func test_practice_lobby_enters_a_configurable_match_with_distinct_named_bots() -> void:
	var runtime := RuntimeGameSession.new(null, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): snapshots.append(snapshot))
	assert_true(runtime.has_method("start_practice"), "Practice opens its own lobby")
	if not runtime.has_method("start_practice"):
		return
	assert_eq(runtime.call("start_practice"), OK)
	var initial: Dictionary = snapshots[-1]
	assert_true(initial.is_practice)
	assert_eq(initial.screen_id, "lobby")
	assert_eq(initial.lobby_unready_guests, 0)
	assert_false(initial.can_add_bot)
	var bots: Array = initial.players.filter(func(player): return player.get("is_bot", false))
	assert_eq(bots.size(), 3)
	var avatars := {}
	for bot in bots:
		assert_false(avatars.has(bot.avatar_id))
		avatars[bot.avatar_id] = true
		assert_true(bot.avatar_id in GameTypes.AVATAR_IDS)
		assert_eq(bot.name, AvatarCatalog.display_name(bot.avatar_id))
		assert_true(bot.ready)
	var bot_id := StringName(bots[0].player_id)
	assert_eq(runtime.call("set_bot_difficulty", bot_id, 2), &"")
	assert_eq(snapshots[-1].players[1].bot_difficulty, 2)
	assert_eq(runtime.call("remove_bot", StringName(bots[1].player_id)), &"")
	assert_true(snapshots[-1].can_add_bot)
	assert_eq(runtime.call("add_bot"), &"")
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", false), &"")
	assert_eq(runtime.update_lobby_setting(&"victory_mode", GameTypes.VictoryMode.SCORE_RACE), &"")
	assert_eq(runtime.start_match(), OK)
	assert_eq(snapshots[-1].screen_id, "match")
	assert_true(snapshots[-1].is_practice)
	assert_false(snapshots[-1].get("can_toggle_zetty", false))
	assert_false(runtime._controller.submit(GameCommand.new(
		&"practice-toggle", &"host", &"toggle_zetty", {}
	), _now()).accepted)
	assert_true(snapshots[-1].phase_deadline_msec > _now())
	assert_eq(runtime.call("remove_bot", bot_id), &"config_locked")
	runtime._controller.state.phase = GameTypes.Phase.COMPLETE
	runtime._controller.state.match_complete = true
	assert_eq(runtime.reset_for_rematch(), OK)
	assert_eq(snapshots[-1].screen_id, "lobby")
	assert_false(snapshots[-1].settings.no_time_limit)
	assert_eq(snapshots[-1].players[1].bot_difficulty, 2)
	runtime.close()


func test_online_hosts_can_add_bots_before_a_guest_and_guests_still_must_ready() -> void:
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira", "avatar_5"), OK)
	transport.lobby_created.emit("ABC234")
	assert_true(runtime.has_method("add_bot"), "An online host can add a bot before a guest arrives")
	if not runtime.has_method("add_bot"):
		runtime.close()
		return
	assert_eq(runtime.call("add_bot"), &"")
	assert_eq(runtime.call("add_bot"), &"")
	assert_true(runtime.has_method("set_bot_avatar"), "Hosts can edit an online bot's avatar")
	var avatar := ""
	if runtime.has_method("set_bot_avatar"):
		var state: MatchState = runtime._controller.state
		for id: String in GameTypes.AVATAR_IDS:
			if id != "avatar_5" and id != state.players[&"bot-1"].avatar_id and id != state.players[&"bot-2"].avatar_id:
				avatar = id
				break
		assert_eq(runtime.call("set_bot_avatar", &"bot-1", "avatar_5"), &"avatar_in_use")
		assert_eq(runtime.call("set_bot_avatar", &"bot-1", avatar), &"")
		assert_eq(runtime.set_bot_difficulty(&"bot-1", 2), &"")
	_connect_peer(transport, "peer-one", "active")
	var guest := _last_snapshot(transport, "peer-one")
	assert_eq(guest.active_player_count, 4)
	assert_eq(guest.players.filter(func(player): return player.get("is_bot", false)).size(), 2)
	if not avatar.is_empty():
		var updated: Dictionary = guest.players.filter(func(player): return player.player_id == "bot-1").front()
		assert_eq(updated.avatar_id, avatar)
		assert_eq(updated.name, AvatarCatalog.display_name(avatar))
		assert_eq(updated.bot_difficulty, 2)
	assert_false(guest.can_add_bot)
	assert_eq(runtime.call("add_bot"), &"active_seats_full")
	assert_eq(runtime.start_match(), ERR_BUSY)
	assert_true(runtime._controller.submit(GameCommand.new(
		&"ready-human", &"peer-one", &"set_lobby_ready", {"ready": true}
	), _now()).accepted)
	assert_eq(runtime.start_match(), OK)
	runtime.close()


func test_practice_hint_calculates_before_click_and_refreshes_after_a_hand_change() -> void:
	var runtime := RuntimeGameSession.new(null, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): snapshots.append(snapshot))
	assert_eq(runtime.start_practice(), OK)
	assert_false(snapshots[-1].has("practice_hint"))
	var state: MatchState = runtime._controller.state
	for id: StringName in state.seat_order.slice(2):
		assert_eq(runtime.remove_bot(id), &"")
	assert_eq(runtime.start_match(), OK)
	state.phase = GameTypes.Phase.HAND_PLAY
	state.active_context = GameTypes.Context.RISE
	var host: PlayerState = state.players[&"host"]
	host.ability_hand.clear()
	host.hand.assign([FullCardState.new(&"hint-card",
		HalfCardState.new(&"hint-front", GameTypes.Context.RISE, 9, GameTypes.Suit.SEA),
		HalfCardState.new(&"hint-back", GameTypes.Context.FALL, 5, GameTypes.Suit.CLOUD))])
	runtime._publish_authority([])
	var hint: Dictionary = snapshots[-1].get("practice_hint", {})
	assert_eq(hint.get("status"), "calculating")
	if hint.is_empty():
		runtime.close()
		return
	var deadline := Time.get_ticks_msec() + 2000
	while hint.get("status") != "ready" and Time.get_ticks_msec() < deadline:
		runtime.poll()
		await Engine.get_main_loop().create_timer(0.01).timeout
		hint = snapshots[-1].get("practice_hint", {})
	assert_eq(hint.get("status"), "ready")
	assert_eq(hint.get("plan", {}).get("score"), 9)
	host.hand[0].first.apply_overrides(GameTypes.Context.RISE, 4, GameTypes.Suit.SEA)
	runtime._publish_authority([])
	assert_eq(snapshots[-1].get("practice_hint", {}).get("status"), "calculating")
	deadline = Time.get_ticks_msec() + 2000
	while snapshots[-1].get("practice_hint", {}).get("status") != "ready" and Time.get_ticks_msec() < deadline:
		runtime.poll()
		await Engine.get_main_loop().create_timer(0.01).timeout
	assert_eq(snapshots[-1].get("practice_hint", {}).get("plan", {}).get("score"), 4)
	runtime.close()


func test_zetty_keeps_the_optimal_suffix_for_a_matching_move_and_replans_after_a_deviation() -> void:
	var runtime := RuntimeGameSession.new(null, Callable(self, "_now"))
	assert_eq(runtime.start_practice(), OK)
	assert_eq(runtime.start_match(), OK)
	var state: MatchState = runtime._controller.state
	state.phase = GameTypes.Phase.HAND_PLAY
	state.active_context = GameTypes.Context.RISE
	var host: PlayerState = state.players[&"host"]
	host.hand.clear()
	for card_number in 2:
		host.hand.append(FullCardState.new(StringName("pair-%d" % card_number),
			HalfCardState.new(StringName("rise-%d" % card_number), GameTypes.Context.RISE, 1, card_number),
			HalfCardState.new(StringName("fall-%d" % card_number), GameTypes.Context.FALL, 5, card_number)))
	host.ability_hand.clear()
	for definition in AbilityCatalog.manipulation_designs():
		if definition.id == &"mirror_rank":
			for copy_number in 2:
				var mirror := AbilityState.new(StringName("mirror-%d" % copy_number), definition)
				mirror.move_to(AbilityState.Zone.HAND, &"host")
				host.ability_hand.append(mirror)
		elif definition.id == &"high_roll":
			var roll := AbilityState.new(&"rng-roll", definition)
			roll.move_to(AbilityState.Zone.HAND, &"host")
			host.ability_hand.append(roll)
	var hint := runtime._practice_hint
	await _wait_for_zetty(hint, state)
	assert_eq(hint.view.get("status"), "ready")
	var plan: Dictionary = hint.view.get("plan", {}).duplicate(true)
	var plays: Array = plan.get("hand_play", [])
	assert_false(plan.has("hand_checkpoints"))
	assert_false(plan.has("submission_checkpoint"))
	assert_eq(plays.size(), 2)
	if plays.size() != 2:
		runtime.close()
		return
	var generation := hint._generation
	host.hand.reverse()
	host.ability_hand.reverse()
	hint.refresh(state, &"host")
	assert_eq(hint._generation, generation, "Changing card order must reuse the same plan")
	_zetty_command(runtime, "open-exploration", &"stage_manipulation", {"copy_id": "rng-roll"})
	assert_eq(hint._generation, generation, "Opening an unplanned card should not launch the solver")
	assert_true(hint.view.get("plan", {}).get("cancel_pending_manipulation", false))
	_zetty_command(runtime, "close-exploration", &"cancel_manipulation")
	assert_eq(hint._generation, generation)
	var first: Dictionary = plays[0]
	_zetty_command(runtime, "open-first", &"stage_manipulation", {"copy_id": str(first.copy_id)})
	assert_eq(hint._generation, generation)
	assert_false(hint.view.get("plan", {}).get("cancel_pending_manipulation", true))
	_zetty_command(runtime, "commit-first", &"commit_manipulation", {"choices": first.choices})
	assert_eq(hint._generation, generation, "The expected deterministic effect must not launch a new search")
	assert_eq(hint.view.get("plan", {}).get("score"), plan.score)
	assert_eq(hint.view.get("plan", {}).get("hand_play"), [plays[1]])
	host.hand_locked = true
	hint.refresh(state, &"host")
	assert_true(hint.view.is_empty())
	host.hand_locked = false
	hint.refresh(state, &"host")
	assert_eq(hint._generation, generation, "Unlocking the same hand should restore the suffix")
	assert_eq(hint.view.get("plan", {}).get("hand_play"), [plays[1]])
	_zetty_command(runtime, "open-second", &"stage_manipulation", {"copy_id": str(plays[1].copy_id)})
	_zetty_command(runtime, "wrong-target", &"commit_manipulation", {"choices": first.choices})
	assert_eq(hint._generation, generation + 1, "The right ability on the wrong target changes the search")
	await _wait_for_zetty(hint, state)
	assert_true(int(hint.view.get("plan", {}).get("score", -1)) < int(plan.score))
	_zetty_command(runtime, "open-rng", &"stage_manipulation", {"copy_id": "rng-roll"})
	assert_eq(hint._generation, generation + 1)
	_zetty_command(runtime, "roll", &"commit_manipulation", {"choices": first.choices})
	assert_eq(hint._generation, generation + 2, "Playing the RNG ability invalidates the guaranteed plan")
	runtime.close()


func test_zetty_keeps_the_plan_when_submitting_its_final_joker_choices() -> void:
	var runtime := RuntimeGameSession.new(null, Callable(self, "_now"))
	assert_eq(runtime.start_practice(), OK)
	assert_eq(runtime.start_match(), OK)
	var state: MatchState = runtime._controller.state
	state.phase = GameTypes.Phase.HAND_PLAY
	state.active_context = GameTypes.Context.RISE
	var host: PlayerState = state.players[&"host"]
	host.ability_hand.clear()
	var joker := HalfCardState.new(&"joker-top", GameTypes.Context.RISE, 0, HalfCardState.NO_SUIT, GameTypes.HalfKind.JOKER)
	joker.initialize_joker_context(GameTypes.Context.RISE)
	host.hand.assign([
		FullCardState.new(&"joker", joker, HalfCardState.new(&"joker-bottom", GameTypes.Context.FALL, 5, GameTypes.Suit.SEA)),
		FullCardState.new(&"ten", HalfCardState.new(&"ten-top", GameTypes.Context.RISE, 10, GameTypes.Suit.SEA),
			HalfCardState.new(&"ten-bottom", GameTypes.Context.FALL, 4, GameTypes.Suit.SEA)),
	])
	var hint := runtime._practice_hint
	await _wait_for_zetty(hint, state)
	assert_eq(hint.view.get("status"), "ready")
	var plan: Dictionary = hint.view.get("plan", {}).duplicate(true)
	if plan.is_empty():
		runtime.close()
		return
	var generation := hint._generation
	var old_value := joker.effective_rank()
	_zetty_command(runtime, "stage-planned-joker", &"stage_hand", {"cards": plan.submission})
	assert_ne(joker.effective_rank(), old_value, "The planned Joker choice must change the authoritative face")
	assert_eq(hint._generation, generation, "Staging the recommended Joker should reuse the score and plan")
	assert_eq(hint.view.get("plan", {}).get("score"), plan.score)
	runtime.close()


func _wait_for_zetty(hint: PracticeHandHint, state: MatchState) -> void:
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		hint.refresh(state, &"host")
		if hint.view.get("status") == "ready":
			return
		await Engine.get_main_loop().create_timer(0.01).timeout


func _zetty_command(runtime: RuntimeGameSession, id: String, kind: StringName, payload: Dictionary = {}) -> void:
	var result: CommandResult = runtime._controller.submit(GameCommand.new(StringName(id), &"host", kind, payload), _now())
	assert_true(result.accepted, "Expected command %s to succeed" % id)
	runtime._publish_authority(result.events)


func test_hosted_zetty_toggle_is_public_but_the_guest_hint_is_private() -> void:
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): snapshots.append(snapshot))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	_connect_peer(transport, "guest", "active")
	_connect_peer(transport, "viewer", "spectator")
	var state: MatchState = runtime._controller.state
	assert_false(runtime._controller.submit(GameCommand.new(
		&"too-early", &"guest", &"toggle_zetty", {}
	), _now()).accepted)
	state.players[&"guest"].ready = true
	assert_eq(runtime.start_match(), OK)
	assert_true(snapshots[-1].get("can_toggle_zetty", false))
	assert_false(_last_snapshot(transport, "viewer").get("can_toggle_zetty", false))
	state.phase = GameTypes.Phase.HAND_PLAY
	state.active_context = GameTypes.Context.RISE
	var guest: PlayerState = state.players[&"guest"]
	guest.ability_hand.clear()
	guest.hand.assign([FullCardState.new(&"hint-card",
		HalfCardState.new(&"hint-front", GameTypes.Context.RISE, 9, GameTypes.Suit.SEA),
		HalfCardState.new(&"hint-back", GameTypes.Context.FALL, 5, GameTypes.Suit.CLOUD))])
	assert_false(runtime._controller.submit(GameCommand.new(
		&"viewer-toggle", &"viewer", &"toggle_zetty", {}
	), _now()).accepted)
	transport.clear_sent()
	var command := {
		"v": GameProtocol.VERSION, "kind": "command", "message_id": "toggle-on",
		"match_id": "shift-match", "sender_id": "guest",
		"payload": {"kind": "toggle_zetty", "player_id": "guest", "command_id": "toggle-on", "payload": {}},
	}
	transport.inject_message("guest", GameProtocol.encode(command))
	var owner := _last_snapshot(transport, "guest")
	assert_true(owner.get("local_zetty_enabled", false))
	var viewer := _last_snapshot(transport, "viewer")
	assert_true(viewer.get("players", []).any(func(player):
		return player.player_id == "guest" and player.get("zetty_enabled", false)
	))
	assert_true(transport.sent.any(func(packet: Dictionary):
		var decoded := GameProtocol.decode(packet.bytes)
		return packet.peer_id == "viewer" and decoded.ok and decoded.envelope.kind == "event_batch" \
			and decoded.envelope.payload.events.any(func(event): return event.kind == "zetty_toggled")
	))
	if owner.is_empty():
		runtime.close()
		return
	var deadline := Time.get_ticks_msec() + 2000
	while owner.get("private_zetty_hint", {}).get("status") == "calculating" and Time.get_ticks_msec() < deadline:
		runtime.poll()
		await Engine.get_main_loop().create_timer(0.01).timeout
		owner = _last_snapshot(transport, "guest")
	assert_eq(owner.get("private_zetty_hint", {}).get("plan", {}).get("score"), 9)
	assert_false(snapshots[-1].has("private_zetty_hint"))
	assert_false(_last_snapshot(transport, "viewer").has("private_zetty_hint"))
	assert_true(MatchState.from_dict(state.to_dict()).players[&"guest"].get("zetty_enabled"))
	command.message_id = "toggle-off"
	command.payload.command_id = "toggle-off"
	transport.inject_message("guest", GameProtocol.encode(command))
	assert_false(_last_snapshot(transport, "guest").get("local_zetty_enabled", false))
	assert_false(_last_snapshot(transport, "guest").has("private_zetty_hint"))
	runtime.close()


func test_hard_bot_replays_its_selected_plan_and_self_buff() -> void:
	var runtime := RuntimeGameSession.new(null, Callable(self, "_now"))
	assert_eq(runtime.start_practice(), OK)
	var controller: MatchController = runtime._controller
	var state := controller.state
	var bot_id := state.seat_order[1]
	for id: StringName in state.seat_order.slice(2):
		assert_eq(runtime.remove_bot(id), &"")
	assert_eq(runtime.set_bot_difficulty(bot_id, 2), &"")
	assert_eq(runtime.start_match(), OK)
	state.phase = GameTypes.Phase.HAND_PLAY
	state.active_context = GameTypes.Context.RISE
	var bot: PlayerState = state.players[bot_id]
	bot.hand.assign([FullCardState.new(&"choice",
		HalfCardState.new(&"top", GameTypes.Context.RISE, 9, GameTypes.Suit.SEA),
		HalfCardState.new(&"bottom", GameTypes.Context.FALL, 5, GameTypes.Suit.CLOUD))])
	for definition in AbilityCatalog.hand_shape_designs():
		if definition.id == &"high_card_buff":
			var buff := AbilityState.new(&"planned-buff", definition)
			buff.move_to(AbilityState.Zone.HAND, bot_id)
			bot.ability_hand.assign([buff])
			break
	assert_true(controller.submit(GameCommand.new(&"host-pass", &"host", &"lock_hand"), _now()).accepted)
	var deadline := Time.get_ticks_msec() + 2500
	while not bot.hand_locked and Time.get_ticks_msec() < deadline:
		runtime.poll()
		await Engine.get_main_loop().create_timer(0.01).timeout
	assert_true(bot.hand_locked, "The authority committed the worker's best hand")
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	runtime.poll()
	assert_eq(bot.provisional_score.final_score if bot.provisional_score != null else -1, 14)
	assert_true(bot.ability_hand.is_empty())
	runtime.close()


func test_timed_bot_submits_a_legal_fallback_near_the_deadline() -> void:
	var runtime := RuntimeGameSession.new(null, Callable(self, "_now"))
	assert_eq(runtime.start_practice(), OK)
	var controller: MatchController = runtime._controller
	var state := controller.state
	var bot_id := state.seat_order[1]
	for id: StringName in state.seat_order.slice(2):
		assert_eq(runtime.remove_bot(id), &"")
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", false), &"")
	assert_eq(runtime.start_match(), OK)
	state.phase = GameTypes.Phase.HAND_PLAY
	state.phase_deadline_msec = _now() + 20
	state.active_context = GameTypes.Context.RISE
	var bot: PlayerState = state.players[bot_id]
	bot.hand.assign([FullCardState.new(&"choice",
		HalfCardState.new(&"top", GameTypes.Context.FALL, 10, GameTypes.Suit.SEA),
		HalfCardState.new(&"bottom", GameTypes.Context.RISE, 5, GameTypes.Suit.CLOUD))])
	assert_true(controller.submit(GameCommand.new(&"host-pass", &"host", &"lock_hand"), _now()).accepted)
	runtime.poll()
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	assert_eq(bot.submitted_faces.size(), 1)
	if not bot.submitted_faces.is_empty():
		assert_eq(bot.submitted_faces[0].half_index, 1)
	runtime.close()


func test_untimed_bot_stops_searching_after_all_human_hands_are_locked() -> void:
	var clock := {"now": 1000}
	var runtime := RuntimeGameSession.new(null, func() -> int: return clock.now)
	assert_eq(runtime.start_practice(), OK)
	var controller: MatchController = runtime._controller
	var state := controller.state
	var bot_id := state.seat_order[1]
	for id: StringName in state.seat_order.slice(2):
		assert_eq(runtime.remove_bot(id), &"")
	assert_eq(runtime.start_match(), OK)
	state.phase = GameTypes.Phase.HAND_PLAY
	state.active_context = GameTypes.Context.RISE
	var bot: PlayerState = state.players[bot_id]
	bot.hand.clear()
	for index in 6:
		bot.hand.append(FullCardState.new(StringName("card-%d" % index),
			HalfCardState.new(StringName("top-%d" % index), index % 3, index + 1, (index + 1) % 3),
			HalfCardState.new(StringName("bottom-%d" % index), (index + 1) % 3, 10 - index, index % 3)))
	bot.ability_hand.clear()
	for definition in AbilityCatalog.manipulation_designs():
		if definition.id in [&"ride_the_cycle", &"against_the_cycle", &"suit_exchange", &"suit_shift", &"mirror_rank"]:
			var ability := AbilityState.new(definition.id, definition)
			ability.move_to(AbilityState.Zone.HAND, bot_id)
			bot.ability_hand.append(ability)
	runtime.poll()
	clock.now += 1000
	runtime.poll()
	assert_false(bot.hand_locked, "The human still has a chance to submit before the bot's wait is capped")
	assert_true(controller.submit(GameCommand.new(&"host-pass", &"host", &"lock_hand"), clock.now).accepted)
	runtime.poll()
	clock.now += 1000
	runtime.poll()
	var worker_deadline := Time.get_ticks_msec() + 750
	while not bot.hand_locked and Time.get_ticks_msec() < worker_deadline:
		await Engine.get_main_loop().create_timer(0.01).timeout
		runtime.poll()
	assert_true(bot.hand_locked, "The bot submits without waiting for the expensive search to finish")
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	runtime.close()


func test_guest_ready_toggle_updates_both_lobbies_with_latest_choice() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://runtime-ready-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var app_scene := preload("res://src/view/app/app_root.tscn")
	var host_app := app_scene.instantiate()
	var guest_app := app_scene.instantiate()
	Engine.get_main_loop().root.add_child(host_app)
	Engine.get_main_loop().root.add_child(guest_app)
	host_app.bind_session(host)
	guest_app.bind_session(guest)
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira", "avatar_11"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah", "avatar_8_2"), OK)
	var assignment := {"peer_id": "peer-one", "role": "active", "display_name": "Noah"}
	guest_transport.join_status.emit("approved", assignment)
	guest_transport.peer_connected.emit("host")
	host_transport.join_status.emit("approved", assignment)
	host_transport.peer_connected.emit("peer-one")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	_deliver(guest_transport, host_transport, "host", "peer-one")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	assert_eq(guest_app.current_screen_id(), &"lobby")
	assert_eq(host_app.presentation_state.private_state().players[0].avatar_id, "avatar_11")
	assert_eq(guest_app.presentation_state.private_state().players[1].avatar_id, "avatar_8")
	for app in [host_app, guest_app]:
		var roster: Control = app.get_node_or_null("SafeArea/ScreenHost/LobbyScreen/Layout/Body/Roster/Scroll/Players")
		assert_true(roster != null, "The lobby displays a scrollable roster")
		if roster == null:
			continue
		assert_eq(roster.get_child_count(), 2)
		var expected := [["Mira", "avatar_11_front.png"], ["Noah", "mascot.tres"]]
		for index in expected.size():
			var entry: Control = roster.get_child(index)
			var portrait := entry.find_child("Avatar", true, false) as TextureRect
			var name_label := entry.find_child("PlayerName", true, false) as Label
			assert_true(portrait != null and name_label != null)
			if portrait != null and name_label != null:
				assert_eq(portrait.texture.resource_path.get_file(), expected[index][1])
				assert_eq(name_label.text, expected[index][0])
	var restored := MatchState.from_dict(host._controller.state.to_dict())
	assert_eq(restored.players[&"peer-one"].avatar_id, "avatar_8")
	assert_eq(host_app.presentation_state.private_state().get("lobby_unready_guests", -1), 1)
	assert_eq(host.start_match(), ERR_BUSY)
	assert_eq(host_app.current_screen_id(), &"lobby")
	var ready: CheckButton = guest_app.get_node_or_null("SafeArea/ScreenHost/LobbyScreen/Layout/Footer/ReadyButton")
	assert_true(ready != null)
	if ready != null:
		ready.button_pressed = true
		_deliver(guest_transport, host_transport, "host", "peer-one")
		_deliver(host_transport, guest_transport, "peer-one", "host")
		assert_true(host_app.presentation_state.private_state().players[1].ready)
		assert_true(guest_app.presentation_state.private_state().players[1].ready)
		assert_true(ready.button_pressed)

		ready.button_pressed = false
		ready.button_pressed = true
		for _pass in range(2):
			_deliver(guest_transport, host_transport, "host", "peer-one")
			_deliver(host_transport, guest_transport, "peer-one", "host")
		assert_true(host_app.presentation_state.private_state().players[1].ready)
		assert_true(guest_app.presentation_state.private_state().players[1].ready)
		assert_true(ready.button_pressed)

		ready.button_pressed = false
		_deliver(guest_transport, host_transport, "host", "peer-one")
		_deliver(host_transport, guest_transport, "peer-one", "host")
		assert_false(host_app.presentation_state.private_state().players[1].ready)
		assert_false(guest_app.presentation_state.private_state().players[1].ready)
		assert_eq(guest_app.presentation_state.private_state().players[1].avatar_id, "avatar_8")
		assert_false(ready.button_pressed)
		assert_eq(host.start_match(), ERR_BUSY)
		ready.button_pressed = true
		_deliver(guest_transport, host_transport, "host", "peer-one")
		_deliver(host_transport, guest_transport, "peer-one", "host")
		assert_eq(host_app.presentation_state.private_state().get("lobby_unready_guests", -1), 0)
		assert_eq(host.start_match(), OK)
		assert_true(host._controller.state.config.no_time_limit)
		assert_eq(host._controller.state.phase_deadline_msec, -1)
		_deliver(guest_transport, host_transport, "host", "peer-one")
		_deliver(host_transport, guest_transport, "peer-one", "host")
		assert_false(host_app.presentation_state.private_state().players[1].ready)
		assert_false(guest_app.presentation_state.private_state().players[1].ready)

	host.close()
	guest.close()
	store.clear()
	host_app.queue_free()
	guest_app.queue_free()
	await Engine.get_main_loop().process_frame


func test_hosted_lobby_avatar_changes_reach_both_players_and_allow_duplicates() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://runtime-avatar-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var app_scene := preload("res://src/view/app/app_root.tscn")
	var host_app := app_scene.instantiate() as AppController
	var guest_app := app_scene.instantiate() as AppController
	Engine.get_main_loop().root.add_child(host_app)
	Engine.get_main_loop().root.add_child(guest_app)
	host_app.bind_session(host)
	guest_app.bind_session(guest)

	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira", "avatar_11"), OK)
	host_transport.lobby_created.emit("ABC234")
	_choose_lobby_avatar(host_app, "Mira", "avatar_9")
	assert_eq(host_app.presentation_state.private_state().players[0].avatar_id, "avatar_9")

	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah", "avatar_8"), OK)
	var assignment := {"peer_id": "peer-one", "role": "active", "display_name": "Noah"}
	guest_transport.join_status.emit("approved", assignment)
	guest_transport.peer_connected.emit("host")
	host_transport.join_status.emit("approved", assignment)
	host_transport.peer_connected.emit("peer-one")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	_deliver(guest_transport, host_transport, "host", "peer-one")
	_deliver(host_transport, guest_transport, "peer-one", "host")

	_choose_lobby_avatar(guest_app, "Noah", "avatar_9")
	_deliver(guest_transport, host_transport, "host", "peer-one")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	for app: AppController in [host_app, guest_app]:
		var players: Array = app.presentation_state.private_state().players
		assert_eq(players[0].avatar_id, "avatar_9")
		assert_eq(players[1].avatar_id, "avatar_9")
	_choose_lobby_avatar(host_app, "Mira", "avatar_11")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	assert_eq(guest_app.presentation_state.private_state().players[0].avatar_id, "avatar_11")

	_ready_lobby_guests(host)
	assert_eq(host.start_match(), OK)
	var after_start: CommandResult = host._controller.submit(GameCommand.new(
		&"in-game-avatar-change", &"peer-one", &"set_avatar", {"avatar_id": "avatar_8"}
	), _now())
	assert_false(after_start.accepted)
	assert_eq(host._controller.state.players[&"peer-one"].avatar_id, "avatar_9")

	host.close()
	guest.close()
	store.clear()
	host_app.queue_free()
	guest_app.queue_free()
	await Engine.get_main_loop().process_frame


func _choose_lobby_avatar(app: AppController, player_name: String, avatar_id: String) -> void:
	var picker := app.find_child("PlayerAvatar", true, false) as MenuButton
	assert_true(picker != null, "%s should have a picker on their own lobby row" % player_name)
	if picker != null:
		assert_eq(picker.get_parent().get_node("PlayerName").text, player_name)
		var index := GameTypes.AVATAR_IDS.find(avatar_id)
		assert_false(picker.get_popup().is_item_disabled(index))
		picker.get_popup().id_pressed.emit(index)


func test_legacy_pouting_mascot_uses_the_same_avatar_in_commands_and_saved_state() -> void:
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	_connect_peer(transport, "peer-one", "active")
	var controller: MatchController = runtime._controller
	var result := controller.submit(GameCommand.new(
		&"legacy-avatar-command", &"peer-one", &"set_avatar", {"avatar_id": "avatar_8_2"}
	), _now())
	assert_true(result.accepted)
	assert_eq(controller.state.players[&"peer-one"].avatar_id, "avatar_8")
	var legacy := controller.state.to_dict()
	for player: Dictionary in legacy.players:
		if player.player_id == "peer-one":
			player.avatar_id = "avatar_8_2"
	var restored := MatchState.from_dict(legacy)
	assert_eq(restored.players[&"peer-one"].avatar_id, "avatar_8")
	runtime.close()


func test_guest_disconnect_before_start_frees_seat_without_finishing_match() -> void:
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): snapshots.append(snapshot))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	_connect_peer(transport, "peer-one", "active")
	transport.close_with_reason("peer-one", "connection_closed")
	assert_eq(snapshots[-1].screen_id, "lobby")
	assert_eq(snapshots[-1].active_player_count, 1)
	assert_eq(snapshots[-1].players.size(), 1)
	assert_false(snapshots[-1].frozen)
	assert_false(snapshots[-1].match_complete)
	assert_eq(runtime.start_match(), ERR_UNAVAILABLE)
	_connect_peer(transport, "peer-two", "active")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	assert_eq(snapshots[-1].phase, GameTypes.Phase.MAIN_1)
	runtime.close()


func test_last_guest_grace_expiry_awards_host_victory_with_spectator_and_pending_player() -> void:
	var time := [1000]
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, func(): return time[0])
	var snapshots: Array[Dictionary] = []
	var events: Array = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): snapshots.append(snapshot))
	runtime.events_applied.connect(func(batch: Array, _sequence: int): events.append_array(batch))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	assert_eq(runtime.update_lobby_setting(&"reconnect_grace_msec", 200), &"")
	_connect_peer(transport, "peer-one", "active")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	_connect_peer(transport, "peer-pending", "active")
	_connect_peer(transport, "peer-watch", "spectator")
	transport.close_with_reason("peer-one", "connection_closed")
	time[0] = 1199
	runtime.poll()
	assert_true(snapshots[-1].frozen)
	assert_false(snapshots[-1].match_complete)

	time[0] = 1200
	runtime.poll()
	var result := snapshots[-1]
	assert_eq(result.phase, GameTypes.Phase.COMPLETE)
	assert_true(result.match_complete)
	assert_false(result.frozen)
	assert_eq(result.winner_id, "host")
	assert_eq(result.get("end_reason", ""), "last_player_standing")
	assert_eq(events.filter(func(event): return event.kind == "match_ended").size(), 1)
	var spectator := _last_snapshot(transport, "peer-watch")
	assert_eq(spectator.winner_id, "host")
	assert_eq(spectator.get("end_reason", ""), "last_player_standing")
	assert_false(spectator.has("private_hand"))
	assert_eq(runtime.reset_for_rematch(), OK)
	assert_eq(snapshots[-1].screen_id, "lobby")
	assert_eq(snapshots[-1].active_player_count, 2)
	runtime.close()


func test_host_leave_waits_for_the_room_close_acknowledgement() -> void:
	var transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(transport, Callable(self, "_now"))
	var app := preload("res://src/view/app/app_root.tscn").instantiate()
	Engine.get_main_loop().root.add_child(app)
	app.bind_session(host)
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	assert_eq(app.current_screen_id(), &"lobby")
	app.get_node("SafeArea/ScreenHost").get_child(0).leave_requested.emit()
	assert_eq(transport.room_close_requests, 1)
	assert_eq(app.current_screen_id(), &"lobby", "Keep the connection open until the room closes")
	transport.transport_failed.emit("host_closed")
	await Engine.get_main_loop().process_frame
	assert_eq(app.current_screen_id(), &"menu")
	app.queue_free()
	await Engine.get_main_loop().process_frame


func test_closed_room_returns_players_and_spectators_to_the_menu_after_peer_loss() -> void:
	for role in ["active", "spectator"]:
		var transport := RuntimeTransport.new()
		var store := ReconnectStore.new("user://room-close-test-%d.json" % Time.get_ticks_usec())
		var session := RuntimeGameSession.new(transport, Callable(self, "_now"), store)
		var app := preload("res://src/view/app/app_root.tscn").instantiate()
		Engine.get_main_loop().root.add_child(app)
		app.bind_session(session)
		assert_eq(session.start_join("ws://127.0.0.1:8080", "ABC234", role, "Noah"), OK)
		app.show_screen(&"lobby", {"room_code": "ABC234"})
		if role == "active":
			assert_eq(store.save("ABC234", &"guest", "seat-token", _now() + 30_000), OK)
		transport.peer_disconnected.emit("host", "connection_lost")
		assert_eq(app.connection_state().reason, "host_lost")
		assert_eq(app.current_screen_id(), &"lobby", "A dropped peer alone does not close the room")
		transport.transport_failed.emit("host_closed")
		await Engine.get_main_loop().process_frame
		assert_eq(app.current_screen_id(), &"menu", "%s should leave the closed room" % role)
		assert_true(store.load_record(_now()).is_empty())
		store.clear()
		app.queue_free()
		await Engine.get_main_loop().process_frame


func test_confirmed_guest_leave_forfeits_immediately_and_host_can_reopen_lobby() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://runtime-leave-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var guest_app := preload("res://src/view/app/app_root.tscn").instantiate()
	Engine.get_main_loop().root.add_child(guest_app)
	guest_app.bind_session(guest)
	var host_snapshots: Array[Dictionary] = []
	host.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): host_snapshots.append(snapshot))
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah"), OK)
	guest_transport.join_status.emit("approved", {"peer_id": "peer-one", "role": "active"})
	guest_transport.peer_connected.emit("host")
	_connect_peer(host_transport, "peer-one", "active")
	_ready_lobby_guests(host)
	assert_eq(host.start_match(), OK)
	_deliver(host_transport, guest_transport, "peer-one", "host")
	assert_eq(guest_app.current_screen_id(), &"match")
	assert_false(store.load_record(_now()).is_empty())
	guest_app.get_node("SafeArea/ScreenHost").get_child(0).get_node("ConfirmLeave").confirmed.emit()
	assert_eq(guest_app.current_screen_id(), &"match")
	assert_false(host_snapshots[-1].match_complete)
	_deliver(guest_transport, host_transport, "host", "peer-one")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	await Engine.get_main_loop().process_frame
	assert_eq(guest_app.current_screen_id(), &"menu")
	assert_true(store.load_record(_now()).is_empty())
	assert_eq(host_snapshots[-1].winner_id, "host")
	assert_eq(host_snapshots[-1].get("end_reason", ""), "last_player_standing")
	assert_false(host_snapshots[-1].frozen)
	assert_eq(host.start_rematch(), ERR_UNAVAILABLE)
	assert_eq(host.reset_for_rematch(), OK)
	assert_eq(host_snapshots[-1].screen_id, "lobby")
	assert_eq(host_snapshots[-1].active_player_count, 1)
	_connect_peer(host_transport, "peer-two", "active")
	_ready_lobby_guests(host)
	assert_eq(host.start_match(), OK)
	host.close()
	guest.close()
	store.clear()
	guest_app.queue_free()
	await Engine.get_main_loop().process_frame


func test_guest_automatically_follows_host_from_results_to_same_lobby() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://results-return-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var guest_app := preload("res://src/view/app/app_root.tscn").instantiate()
	Engine.get_main_loop().root.add_child(guest_app)
	guest_app.bind_session(guest)
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah"), OK)
	guest_transport.join_status.emit("approved", {"peer_id": "noah", "role": "active"})
	guest_transport.peer_connected.emit("host")
	_connect_peer(host_transport, "noah", "active")
	_ready_lobby_guests(host)
	assert_eq(host.start_match(), OK)
	_deliver(host_transport, guest_transport, "noah", "host")
	assert_eq(guest_app.current_screen_id(), &"match")

	var state: MatchState = host._controller.state
	state.phase = GameTypes.Phase.COMPLETE
	state.match_complete = true
	state.winner_id = &"host"
	host._host_session.publish_state_change([])
	_deliver(host_transport, guest_transport, "noah", "host")
	assert_eq(guest_app.current_screen_id(), &"results")

	assert_eq(host.reset_for_rematch(), OK)
	_deliver(host_transport, guest_transport, "noah", "host")
	assert_eq(guest_app.current_screen_id(), &"lobby")
	var lobby: Dictionary = guest_app.presentation_state.private_state()
	assert_eq(lobby.get("room_code"), "ABC234")
	assert_eq(lobby.get("private_player_id"), "noah")
	assert_false(lobby.get("is_host", true))
	assert_false(lobby.get("match_started", true))
	host.close()
	guest.close()
	store.clear()
	guest_app.queue_free()
	await Engine.get_main_loop().process_frame


func test_reconnected_guest_leaves_results_before_rejoining_a_full_room() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://results-leave-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var guest_app := preload("res://src/view/app/app_root.tscn").instantiate()
	Engine.get_main_loop().root.add_child(guest_app)
	guest_app.bind_session(guest)
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(host.add_bot(), &"")
	assert_eq(host.add_bot(), &"")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah"), OK)
	guest_transport.join_status.emit("approved", {"peer_id": "noah", "role": "active"})
	guest_transport.peer_connected.emit("host")
	_connect_peer(host_transport, "noah", "active")
	_ready_lobby_guests(host)
	assert_eq(host.start_match(), OK)
	var state: MatchState = host._controller.state
	var token: String = state.players[&"noah"].reconnect_token
	host_transport.close_with_reason("noah", "connection_closed")
	assert_true(host._host_session.reconnect_peer("restored-route", &"noah", token).accepted)
	state.phase = GameTypes.Phase.COMPLETE
	state.match_complete = true
	state.winner_id = &"noah"
	state.players[&"noah"].match_score = 420
	host._host_session.publish_state_change([])
	_deliver(host_transport, guest_transport, "restored-route", "host")
	assert_eq(guest_app.current_screen_id(), &"results")
	guest_app.get_node("SafeArea/ScreenHost/ResultsScreen/Layout/Actions/MenuButton").pressed.emit()
	assert_eq(guest_app.current_screen_id(), &"results", "Keep the route open until the host accepts the leave")
	_deliver(guest_transport, host_transport, "host", "restored-route")
	_deliver(host_transport, guest_transport, "restored-route", "host")
	await Engine.get_main_loop().process_frame
	assert_eq(guest_app.current_screen_id(), &"menu")
	assert_false(&"noah" in state.seat_order, "The old seat must be freed before any transport disconnect")
	assert_eq(state.players[&"noah"].match_score, 420, "The finished match still has its final standings")

	_connect_peer(host_transport, "noah-new", "active")
	assert_eq(host.reset_for_rematch(), OK)
	host_transport.close_with_reason("restored-route", "connection_closed")
	var roster: Array[StringName] = host._controller.state.seat_order
	assert_eq(roster, [&"host", &"bot-1", &"bot-2", &"noah-new"])
	assert_true(host._bots.has(&"bot-1") and host._bots.has(&"bot-2"))
	host.close()
	guest.close()
	store.clear()
	guest_app.queue_free()
	await Engine.get_main_loop().process_frame


func test_fresh_guest_gateway_readies_after_reconnecting_to_the_same_seat() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://ready-reload-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var old_gateway := UICommandGateway.new()
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah"), OK)
	guest_transport.join_status.emit("approved", {"peer_id": "noah", "role": "active"})
	guest_transport.peer_connected.emit("host")
	_connect_peer(host_transport, "noah", "active")
	_deliver(host_transport, guest_transport, "noah", "host")
	old_gateway.bind_session(guest)
	var old_request := old_gateway.send(&"set_lobby_ready", {"ready": true})
	_deliver(guest_transport, host_transport, "host", "noah")
	_deliver(host_transport, guest_transport, "noah", "host")
	assert_eq(host.start_match(), OK)

	var state: MatchState = host._controller.state
	var player: PlayerState = state.players[&"noah"]
	var token := player.reconnect_token
	assert_false(player.ready)
	old_gateway.bind_session(null)
	host_transport.close_with_reason("noah", "connection_closed")
	assert_true(host._host_session.reconnect_peer("restored-route", &"noah", token).accepted)
	_deliver(host_transport, guest_transport, "restored-route", "host")
	var fresh_gateway := UICommandGateway.new()
	fresh_gateway.bind_session(guest)
	var new_request := fresh_gateway.send(&"set_ready", {"ready": true})
	assert_ne(new_request, old_request)
	_deliver(guest_transport, host_transport, "host", "restored-route")
	_deliver(host_transport, guest_transport, "restored-route", "host")
	assert_true(player.ready, "A fresh page's first Ready must update the original seat")
	fresh_gateway.bind_session(null)
	guest.close()
	host.close()
	store.clear()


func test_completed_online_match_saves_the_same_replay_on_host_and_guest() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var store := ReconnectStore.new("user://replay-history-test-%d.json" % Time.get_ticks_usec())
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	host._replay_library = ReplayLibrary.new("user://replay-tests/" + ReplayLibrary.new_id())
	guest._replay_library = ReplayLibrary.new("user://replay-tests/" + ReplayLibrary.new_id())
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah"), OK)
	guest_transport.join_status.emit("approved", {"peer_id": "noah", "role": "active"})
	guest_transport.peer_connected.emit("host")
	_connect_peer(host_transport, "noah", "active")
	_deliver(host_transport, guest_transport, "noah", "host")
	_ready_lobby_guests(host)
	assert_eq(host.start_match(), OK)
	_deliver(host_transport, guest_transport, "noah", "host")
	assert_true(host._replay_library.entries("match").is_empty())
	assert_true(guest._replay_library.entries("match").is_empty())
	assert_false(guest._client_session.latest_snapshot.players[0].has("spectator_hand"))
	host._controller.state.match_complete = true
	host._publish_authority(host._controller._complete_end(_now()))
	var now := _now()
	for step: int in 12:
		host._host_session._send_replay_chunks(now + step * 80)
		_deliver(host_transport, guest_transport, "noah", "host")
	var host_rows := host._replay_library.entries("match")
	var guest_rows := guest._replay_library.entries("match")
	assert_eq(host_rows.size(), 1)
	assert_eq(guest_rows.size(), 1)
	if not host_rows.is_empty() and not guest_rows.is_empty():
		assert_eq(host_rows[0].id, guest_rows[0].id)
		assert_eq(guest_rows[0].player_id, "noah")
		var record := guest._replay_library.load_match(guest_rows[0].id)
		assert_true(record.timeline[0][2].delta.players[0].has("spectator_hand"))
		host._replay_library.remove("match", host_rows[0].id)
		guest._replay_library.remove("match", guest_rows[0].id)
	host.close()
	guest.close()
	store.clear()


func _ready_lobby_guests(runtime: RuntimeGameSession) -> void:
	var controller := runtime._controller as MatchController
	for player_id: StringName in controller.state.seat_order:
		if player_id != &"host":
			assert_true(controller.submit(GameCommand.new(
				&"ready-for-start", player_id, &"set_lobby_ready", {"ready": true}
			), _now()).accepted)


func _deliver(from: RuntimeTransport, to: RuntimeTransport, recipient: String, sender: String) -> void:
	var packets := from.sent.duplicate()
	from.clear_sent()
	for packet in packets:
		if packet.peer_id == recipient:
			to.inject_message(sender, packet.bytes)


func _connect_peer(transport: RuntimeTransport, id: String, role: String) -> void:
	transport.join_status.emit("approved", {"peer_id": id, "role": role, "display_name": id})
	transport.peer_connected.emit(id)


func _last_snapshot(transport: RuntimeTransport, peer_id: String) -> Dictionary:
	for index in range(transport.sent.size() - 1, -1, -1):
		var packet := transport.sent[index]
		if packet.peer_id == peer_id:
			var decoded := GameProtocol.decode(packet.bytes)
			if decoded.ok and decoded.envelope.kind == "snapshot":
				return decoded.envelope.payload.state
	return {}


func test_host_runtime_builds_authority_after_first_active_peer_and_projects_names() -> void:
	var transport := RuntimeTransport.new()
	var runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	var results: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int):
		snapshots.append(snapshot)
	)
	runtime.command_result_received.connect(func(message_id: String, result: Dictionary):
		results.append({"message_id": message_id, "result": result})
	)

	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	assert_eq(transport.hosted_url, "ws://127.0.0.1:8080")
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", false), &"")
	transport.lobby_created.emit("ABC234")
	assert_eq(snapshots[-1].screen_id, "lobby")
	assert_eq(snapshots[-1].room_code, "ABC234")
	assert_eq(snapshots[-1].players[0].name, "Mira")

	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("peer-one")
	var joined: Dictionary = snapshots[-1]
	assert_eq(joined.active_player_count, 2)
	assert_eq(joined.players.map(func(player): return player.name), ["Mira", "Noah"])
	assert_true(joined.has("private_hand"))
	assert_eq(joined.private_hand.size(), 6)
	assert_eq(joined.private_abilities.size(), 3)
	assert_true(transport.sent.any(func(entry):
		return entry.peer_id == "peer-one"
	))
	for _index in range(3):
		runtime.poll()
	assert_false(runtime._controller.state.config.match_started)
	assert_eq(runtime._controller.state.phase, GameTypes.Phase.START)
	assert_eq(runtime._controller.state.players[&"host"].ability_hand.size(), 3)
	assert_eq(runtime.submit_command("lobby-ready", {
		"command_id": "lobby-ready-command",
		"kind": "set_ready",
		"payload": {"ready": true},
	}), OK)
	assert_true(results[-1].result.accepted)
	assert_false(runtime._controller.state.config.match_started)
	assert_eq(runtime._controller.state.phase, GameTypes.Phase.START)
	assert_eq(runtime._controller.state.players[&"host"].ability_hand.size(), 3)

	transport.clear_sent()
	transport.join_status.emit("approved", {
		"peer_id": "peer-two", "role": "active", "display_name": "Iris",
	})
	transport.peer_connected.emit("peer-two")
	var third_player: Dictionary = snapshots[-1].players.filter(
		func(player): return player.player_id == "peer-two"
	)[0]
	assert_false(third_player.pending)
	var peer_two_messages := transport.sent.filter(
		func(entry): return entry.peer_id == "peer-two"
	)
	var peer_two_snapshot = preload("res://src/network/game_protocol.gd").decode(
		peer_two_messages[-1].bytes
	).envelope.payload.state
	assert_eq(peer_two_snapshot.private_hand.size(), 6)
	assert_eq(peer_two_snapshot.private_abilities.size(), 3)
	var failures: Array[String] = []
	runtime.session_failed.connect(func(reason: String): failures.append(reason))
	transport.transport_failed.emit("signaling_closed")
	assert_eq(transport.signaling_reconnects, 1)
	assert_true(failures.is_empty())

	var opening_abilities: Array = snapshots[-1].private_abilities.map(func(ability): return ability.copy_id)
	transport.clear_sent()
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	assert_eq(snapshots[-1].phase, GameTypes.Phase.MAIN_1)
	assert_eq(snapshots[-1].private_abilities.map(func(ability): return ability.copy_id), opening_abilities)
	assert_eq(snapshots[-1].phase_deadline_msec, _now() + runtime._controller.state.config.public_hard_limit_msec)
	var guest_opening := transport.sent.filter(
		func(entry): return entry.peer_id == "peer-two"
	)
	var guest_snapshot = preload("res://src/network/game_protocol.gd").decode(
		guest_opening[-1].bytes
	).envelope.payload.state
	assert_eq(guest_snapshot.phase, GameTypes.Phase.MAIN_1)
	assert_eq(
		guest_snapshot.private_abilities.map(func(ability): return ability.copy_id),
		peer_two_snapshot.private_abilities.map(func(ability): return ability.copy_id)
	)
	assert_eq(snapshots[-1].private_hand.size(), 6)
	assert_eq(snapshots[-1].private_abilities.size(), 3)
	assert_eq(runtime.start_match(), ERR_ALREADY_IN_USE)
	assert_eq(runtime.submit_command("invalid-start-request", {
		"command_id": "invalid-start-request-command",
		"kind": "set_replenishment_request",
		"payload": {"request": {0: 2}},
	}), OK)
	assert_false(results[-1].result.accepted)
	assert_eq(results[-1].result.error_code, "command_not_allowed_in_phase")
	assert_eq(runtime.submit_command("ready-host", {
		"command_id": "ready-host-command",
		"kind": "set_ready",
		"payload": {"ready": true},
	}), OK)
	assert_eq(results[-1].message_id, "ready-host")
	assert_true(results[-1].result.accepted)
	assert_eq(snapshots[-1].screen_id, "match")
	runtime.close()


func test_host_switches_victory_defaults_and_starts_an_untimed_match() -> void:
	var transport := RuntimeTransport.new()
	var runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int):
		snapshots.append(snapshot)
	)
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	assert_true(snapshots[-1].settings.no_time_limit)
	assert_eq(snapshots[-1].settings.victory_mode, GameTypes.VictoryMode.SCORE_RACE)
	assert_eq(snapshots[-1].settings.victory_target, 1_000)
	assert_false(snapshots[-1].settings.has("base_score_mode"))
	assert_eq(runtime.update_lobby_setting(&"base_score_mode", 1), &"invalid_setting")
	assert_eq(runtime.update_lobby_setting(&"victory_mode", GameTypes.VictoryMode.ROUND_WIN_RACE), &"")
	assert_eq(snapshots[-1].settings.victory_target, 10)
	assert_eq(runtime.update_lobby_setting(&"victory_target", 7), &"")
	assert_eq(runtime.update_lobby_setting(&"victory_mode", GameTypes.VictoryMode.ROUND_WIN_RACE), &"")
	assert_eq(snapshots[-1].settings.victory_target, 7)
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", true), &"")

	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("peer-one")
	assert_eq(runtime.update_lobby_setting(&"victory_mode", GameTypes.VictoryMode.SCORE_RACE), &"")
	assert_eq(snapshots[-1].settings.victory_target, 1_000)
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", false), &"")
	assert_eq(runtime.update_lobby_setting(&"hand_timer_msec", 65_000), &"")
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", true), &"")
	assert_true(snapshots[-1].settings.get("no_time_limit", false))
	assert_eq(snapshots[-1].settings.hand_timer_msec, 65_000)
	var guest_snapshot: Dictionary = GameProtocol.decode(transport.sent[-1].bytes).envelope.payload.state
	assert_true(guest_snapshot.settings.get("no_time_limit", false))
	assert_eq(guest_snapshot.settings.victory_target, 1_000)
	assert_false(guest_snapshot.settings.has("base_score_mode"))
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	var state: MatchState = runtime._controller.state
	var saved_config := state.config.to_dict()
	assert_true(MatchConfig.from_dict(saved_config).no_time_limit)
	saved_config.erase("no_time_limit")
	assert_false(MatchConfig.from_dict(saved_config).no_time_limit)
	assert_eq(state.phase_deadline_msec, -1)
	var late := _now() + 500_000
	runtime._controller.tick(late)
	assert_eq(state.phase, GameTypes.Phase.MAIN_1)
	for player_id in state.seat_order:
		var ready := GameCommand.new(&"ready-untimed", player_id, &"set_ready", {"ready": true})
		assert_true(runtime._controller.submit(ready, late).accepted)
	assert_eq(state.phase, GameTypes.Phase.HAND_PLAY)
	assert_eq(state.phase_deadline_msec, -1)
	assert_eq(runtime.update_lobby_setting(&"no_time_limit", false), &"config_locked")
	runtime.close()


func test_runtime_config_uses_recipe_with_all_four_ability_categories() -> void:
	var transport := RuntimeTransport.new()
	var runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("peer-one")

	var definitions: Array = runtime._controller.state.config.ability_definitions
	var counts := {}
	var timing_counts := {}
	for definition in definitions:
		counts[definition.id] = int(counts.get(definition.id, 0)) + 1
		timing_counts[definition.timing] = int(timing_counts.get(definition.timing, 0)) + 1
	assert_eq(definitions.size(), 98)
	assert_eq(counts.size(), 50)
	assert_eq(timing_counts[AbilityDefinition.Timing.HAND_MANIPULATION], 60)
	assert_eq(timing_counts[AbilityDefinition.Timing.HAND_SHAPE], 8)
	assert_eq(timing_counts[AbilityDefinition.Timing.SABOTAGE], 13)
	assert_eq(timing_counts[AbilityDefinition.Timing.FIELD], 17)
	assert_false(definitions.any(func(definition):
		return str(definition.id).begins_with("placeholder_ability_")
	))
	var contexts: Array = runtime._controller.state.config.context_definitions
	var contexts_by_id := {}
	for definition in contexts:
		contexts_by_id[definition.id] = definition
	assert_eq(contexts.size(), 40)
	assert_eq(contexts_by_id.all_contexts_1.priority, 10)
	assert_eq(contexts_by_id.all_contexts_1.multiplier.numerator, 5)
	assert_eq(contexts_by_id.all_contexts_1.multiplier.denominator, 4)
	assert_eq(contexts_by_id.rise_12.priority, 101)
	assert_eq(contexts_by_id.rise_12.multiplier.numerator, 11)
	assert_eq(contexts_by_id.rise_12.multiplier.denominator, 4)
	assert_eq(contexts_by_id.rise_5.multiplier.numerator, 5)
	assert_eq(contexts_by_id.rise_5.multiplier.denominator, 4)
	assert_eq(contexts_by_id.rise_flourish_5.multiplier.numerator, 19)
	assert_eq(contexts_by_id.rise_flourish_5.multiplier.denominator, 8)
	var normals: Array = runtime._controller.state.config.normal_definitions
	var normals_by_id := {}
	var normal_categories := {}
	for definition in normals:
		normals_by_id[definition.id] = definition
		normal_categories[definition.broad_category_id] = true
	assert_eq(normals.size(), 18)
	assert_eq(normal_categories.keys().size(), 5)
	assert_eq(normals_by_id.pair.priority, 20)
	assert_eq(normals_by_id.pair.multiplier.numerator, 5)
	assert_eq(normals_by_id.pair.multiplier.denominator, 4)
	assert_eq(normals_by_id.four_house.rule_parameters.group_sizes, [4, 2])
	assert_eq(normals_by_id.six_kind.priority, 190)
	assert_eq(normals_by_id.six_kind.multiplier.numerator, 6)
	assert_eq(normals_by_id.six_kind.multiplier.denominator, 1)
	assert_false(normals.all(func(definition):
		return definition.multiplier.numerator == 1 and definition.multiplier.denominator == 1
	))
	runtime.close()


func test_runtime_end_discard_uses_owner_choices_and_rejects_wrong_count() -> void:
	var transport := RuntimeTransport.new()
	var runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	var snapshots: Array[Dictionary] = []
	var results: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int):
		snapshots.append(snapshot)
	)
	runtime.command_result_received.connect(func(message_id: String, result: Dictionary):
		results.append({"message_id": message_id, "result": result})
	)
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("peer-one")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)

	var state = runtime._controller.state
	var host = state.players[&"host"]
	host.ability_hand.append_array(state.ability_deck.draw(&"host", 2, state.rng))
	state.ability_deck.discard(state.players[&"peer-one"].ability_hand.pop_back())
	state.phase = GameTypes.Phase.MAIN_2
	state.phase_started_msec = 1000
	state.phase_deadline_msec = 6000
	state.reaction_deadline_msec = 1000
	host.ready = true
	state.players[&"peer-one"].ready = true
	var end_events: Array = runtime._controller.tick(1000)
	runtime._host_session.publish_state_change(end_events)

	assert_eq(snapshots[-1].phase, GameTypes.Phase.END)
	assert_eq(snapshots[-1].private_abilities.size(), 5)
	assert_eq(snapshots[-1].required_ability_discards, 3)
	var chosen_ids := [
		str(host.ability_hand[0].copy_id), str(host.ability_hand[1].copy_id),
		str(host.ability_hand[2].copy_id),
	]
	assert_eq(runtime.submit_command("wrong-end-discard", {
		"command_id": "wrong-end-discard-command",
		"kind": "choose_ability_discards",
		"payload": {"copy_ids": [chosen_ids[0]]},
	}), OK)
	assert_false(results[-1].result.accepted)
	assert_eq(results[-1].result.error_code, "incorrect_discard_count")
	assert_eq(host.ability_hand.size(), 5)

	assert_eq(runtime.submit_command("chosen-end-discard", {
		"command_id": "chosen-end-discard-command",
		"kind": "choose_ability_discards",
		"payload": {"copy_ids": chosen_ids},
	}), OK)
	assert_true(results[-1].result.accepted)
	assert_eq(host.ability_hand.size(), 2)
	for copy_id in chosen_ids:
		assert_false(host.ability_hand.any(func(ability):
			return str(ability.copy_id) == copy_id
		))
	assert_eq(snapshots[-1].phase, GameTypes.Phase.START)
	runtime.close()


func test_host_recipe_updates_existing_deck_and_public_catalog_before_start() -> void:
	var transport := RuntimeTransport.new()
	var clock_value := [1000]
	var runtime = RuntimeGameSession.new(transport, func(): return clock_value[0])
	var snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int):
		snapshots.append(snapshot)
	)
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	assert_eq(snapshots[-1].get("ability_catalog", {}).size(), 60)
	var recipe := AbilityCatalog.provisional_deck_recipe()
	recipe[&"context_exchange"] = 1
	assert_eq(runtime.update_lobby_setting(&"ability_deck_recipe", recipe), &"")
	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("peer-one")
	assert_eq(snapshots[-1].get("ability_catalog", {}).get("context_exchange", {}).get("copies"), 1)
	var previous_hand: Array = snapshots[-1].private_hand
	var previous_connection: Dictionary = snapshots[-1].get("private_connection", {})
	# A lobby can remain open past the round's Start timer while the host edits.
	_transport_heartbeat(transport, 1000)
	runtime.poll()
	for step in range(1, 5):
		clock_value[0] += 6000
		_transport_heartbeat(transport, clock_value[0])
		runtime.poll()
	assert_eq(runtime._controller.state.phase, GameTypes.Phase.START)
	transport.clear_sent()
	recipe[&"context_exchange"] = 0
	recipe[&"mirror_rank"] = 5
	recipe[&"even_rank_favor"] = 1
	assert_eq(runtime.update_lobby_setting(&"ability_deck_recipe", recipe), &"")
	var latest: Dictionary = snapshots[-1]
	assert_eq(latest.get("ability_catalog", {}).get("context_exchange", {}).get("copies"), 0)
	assert_eq(latest.get("ability_catalog", {}).get("mirror_rank", {}).get("copies"), 5)
	assert_eq(latest.get("ability_catalog", {}).get("even_rank_favor", {}).get("copies"), 1)
	assert_eq(latest.private_hand, previous_hand)
	assert_eq(latest.get("private_connection", {}), previous_connection)
	var deck_cards: Array = runtime._controller.state.ability_deck.to_dict().cards
	assert_eq(deck_cards.size(), 96)
	assert_eq(deck_cards.filter(func(card): return card.definition.id == "context_exchange").size(), 0)
	assert_eq(deck_cards.filter(func(card): return card.definition.id == "mirror_rank").size(), 5)
	var guest_runtime := RuntimeGameSession.new()
	var guest_snapshots: Array[Dictionary] = []
	guest_runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int):
		guest_snapshots.append(snapshot)
	)
	var guest_received_recipe := false
	for entry in transport.sent:
		var decoded := preload("res://src/network/game_protocol.gd").decode(entry.bytes)
		if decoded.envelope.get("kind") != "snapshot":
			continue
		var guest: Dictionary = decoded.envelope.payload.state
		assert_eq(guest.get("ability_catalog", {}), latest.get("ability_catalog", {}))
		assert_true(entry.bytes.size() < 60 * 1024, "Leave room in the WebRTC receive buffer")
		assert_false(guest.has("scoring_catalog"), "Only send one copy of the scoring definitions")
		guest_runtime._on_client_snapshot(guest, int(decoded.envelope.payload.sequence))
		assert_eq(guest_snapshots[-1].scoring_catalog, latest.scoring_catalog)
		guest_received_recipe = true
	assert_true(guest_received_recipe)
	guest_runtime.close()

	assert_eq(runtime.update_lobby_setting(&"ability_deck_recipe", {"unrecognized": 2}), &"invalid_ability_deck_recipe")
	assert_eq(runtime.update_lobby_setting(&"ability_deck_recipe", {"mirror_rank": 2}), &"insufficient_ability_cards")
	assert_eq(runtime._controller.state.ability_deck.to_dict().cards, deck_cards)
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	assert_eq(runtime.update_lobby_setting(&"ability_deck_recipe", recipe), &"config_locked")

	var guest_token: String = runtime._controller.state.players[&"peer-one"].reconnect_token
	runtime._controller.state.match_complete = true
	runtime._controller.state.phase = GameTypes.Phase.COMPLETE
	assert_eq(runtime.reset_for_rematch(), OK)
	assert_eq(snapshots[-1].screen_id, "lobby")
	assert_eq(snapshots[-1].get("ability_catalog", {}).get("mirror_rank", {}).get("copies"), 5)
	assert_eq(runtime._controller.state.players[&"peer-one"].reconnect_token, guest_token)
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	assert_eq(snapshots[-1].phase, GameTypes.Phase.MAIN_1)
	assert_eq(snapshots[-1].private_abilities.size(), 3)
	runtime.close()


func test_guest_restores_catalogs_omitted_from_ready_snapshots() -> void:
	var host_transport := RuntimeTransport.new()
	var guest_transport := RuntimeTransport.new()
	var store := ReconnectStore.new("user://catalog-cache-test-%d.json" % Time.get_ticks_usec())
	var host := RuntimeGameSession.new(host_transport, Callable(self, "_now"))
	var guest := RuntimeGameSession.new(guest_transport, Callable(self, "_now"), store)
	var guest_snapshots: Array[Dictionary] = []
	guest.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): guest_snapshots.append(snapshot))
	assert_eq(host.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	host_transport.lobby_created.emit("ABC234")
	assert_eq(guest.start_join("ws://127.0.0.1:8080", "ABC234", "active", "Noah"), OK)
	_connect_peer(guest_transport, "peer-one", "active")
	guest_transport.peer_connected.emit("host")
	_connect_peer(host_transport, "peer-one", "active")
	var first := _last_snapshot(host_transport, "peer-one")
	assert_true(first.has("ability_catalog"), "A new connection must receive the full catalogue")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	_deliver(guest_transport, host_transport, "host", "peer-one")
	host.submit_command("ready-host", {"command_id": "cache-ready-host", "kind": "set_lobby_ready", "payload": {"ready": true}})
	var compact := _last_snapshot(host_transport, "peer-one")
	assert_eq(compact.catalog_revision, first.catalog_revision)
	assert_false(compact.has("ability_catalog"))
	assert_false(compact.lobby_settings.has("normal_definitions"))
	assert_false(compact.lobby_settings.has("context_definitions"))
	assert_true(host_transport.sent[-1].bytes.size() < 30 * 1024, "Allow two Ready snapshots in the WebRTC receive buffer")
	_deliver(host_transport, guest_transport, "peer-one", "host")
	var restored := guest_snapshots[-1]
	assert_true(restored.players[0].ready)
	assert_eq(restored.ability_catalog, first.ability_catalog)
	assert_eq(restored.lobby_settings.normal_definitions, first.lobby_settings.normal_definitions)
	assert_eq(restored.lobby_settings.context_definitions, first.lobby_settings.context_definitions)
	assert_false(restored.scoring_catalog.normal.is_empty())

	var changed_recipe := AbilityCatalog.provisional_deck_recipe()
	changed_recipe[&"context_exchange"] = 1
	assert_eq(host.update_lobby_setting(&"ability_deck_recipe", changed_recipe), &"")
	var changed := _last_snapshot(host_transport, "peer-one")
	assert_true(changed.catalog_revision > compact.catalog_revision)
	assert_eq(changed.ability_catalog.context_exchange.copies, 1)
	_deliver(host_transport, guest_transport, "peer-one", "host")
	assert_eq(guest_snapshots[-1].ability_catalog.context_exchange.copies, 1)
	guest.close()
	host.close()
	store.clear()


func test_results_rematch_starts_fresh_round_in_the_same_room() -> void:
	var app = preload("res://src/view/app/app_root.tscn").instantiate()
	Engine.get_main_loop().root.add_child(app)
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	app.bind_session(runtime)
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("peer-one")
	assert_eq(runtime.update_lobby_setting(&"victory_target", 25), &"")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	transport.join_status.emit("approved", {
		"peer_id": "peer-late", "role": "active", "display_name": "Ren",
	})
	transport.peer_connected.emit("peer-late")
	transport.join_status.emit("approved", {
		"peer_id": "peer-watch", "role": "spectator", "display_name": "Iris",
	})
	transport.peer_connected.emit("peer-watch")
	var completed: MatchState = runtime._controller.state
	assert_true(completed.players[&"peer-late"].pending)
	var guest_token: String = completed.players[&"peer-one"].reconnect_token
	completed.round_number = 4
	completed.players[&"host"].match_score = 25
	completed.players[&"host"].round_wins = 1
	completed.match_complete = true
	completed.winner_id = &"host"
	completed.phase = GameTypes.Phase.COMPLETE
	runtime._host_session.publish_state_change([])
	assert_eq(app.current_screen_id(), &"results")
	var screens: Array[String] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int):
		screens.append(snapshot.screen_id)
	)
	transport.clear_sent()
	app.get_node("SafeArea/ScreenHost").get_child(0).get_node("Layout/Actions/RematchButton").pressed.emit()

	assert_eq(app.current_screen_id(), &"match")
	assert_eq(screens, ["match"])
	var snapshot: Dictionary = app.presentation_state.private_state()
	assert_eq(snapshot.phase, GameTypes.Phase.MAIN_1)
	assert_eq(snapshot.round_number, 1)
	assert_false(snapshot.match_complete)
	assert_eq(snapshot.winner_id, "")
	assert_eq(snapshot.room_code, "ABC234")
	assert_eq(snapshot.settings.victory_target, 25)
	assert_eq(snapshot.players.map(func(player): return player.name), ["Mira", "Noah", "Ren", "Iris"])
	assert_true(snapshot.players.all(func(player): return player.match_score == 0 and player.round_wins == 0))
	assert_eq(runtime.update_lobby_setting(&"victory_target", 30), &"config_locked")

	var peer_snapshots := {}
	for entry in transport.sent:
		var envelope: Dictionary = GameProtocol.decode(entry.bytes).envelope
		if envelope.kind != "snapshot":
			continue
		var projected: Dictionary = envelope.payload.state
		assert_eq(projected.phase, GameTypes.Phase.MAIN_1)
		assert_eq(projected.room_code, "ABC234")
		peer_snapshots[entry.peer_id] = projected
	assert_eq(peer_snapshots.size(), 3)
	assert_eq(peer_snapshots.get("peer-one", {}).get("private_connection", {}).get("reconnect_token"), guest_token)
	assert_eq(peer_snapshots.get("peer-late", {}).get("private_player_id"), "peer-late")
	assert_eq(peer_snapshots.get("peer-late", {}).get("private_hand", []).size(), 6)
	assert_eq(peer_snapshots.get("peer-watch", {}).get("local_role"), "spectator")
	assert_false(peer_snapshots.get("peer-watch", {}).has("private_hand"))
	runtime.close()
	app.queue_free()
	await Engine.get_main_loop().process_frame


func test_last_place_zetty_hint_eligibility_is_private_on_each_scored_result() -> void:
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	var host_snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): host_snapshots.append(snapshot))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	_connect_peer(transport, "noah", "active")
	_connect_peer(transport, "ren", "active")
	_connect_peer(transport, "viewer", "spectator")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	assert_false(_last_snapshot(transport, "noah").has("show_last_place_zetty_hint"))

	var scored_result := {&"host": [1000, 3], &"noah": [4, 2], &"ren": [45, 1]}
	_publish_completed_result(runtime, scored_result)
	assert_true(_last_snapshot(transport, "noah").get("show_last_place_zetty_hint", false))
	assert_false(_last_snapshot(transport, "ren").has("show_last_place_zetty_hint"))
	assert_false(_last_snapshot(transport, "viewer").has("show_last_place_zetty_hint"))
	assert_false(host_snapshots[-1].has("show_last_place_zetty_hint"))
	transport.clear_sent()
	runtime._host_session.publish_state_change([])
	assert_true(_last_snapshot(transport, "noah").get("show_last_place_zetty_hint", false))

	assert_eq(runtime.start_rematch(), OK)
	var token: String = runtime._controller.state.players[&"noah"].reconnect_token
	transport.close_with_reason("noah", "connection_closed")
	assert_true(runtime._host_session.reconnect_peer("noah-restored", &"noah", token).accepted)
	assert_false(_last_snapshot(transport, "noah-restored").has("show_last_place_zetty_hint"))
	_publish_completed_result(runtime, scored_result)
	var reconnected := _last_snapshot(transport, "noah-restored")
	assert_eq(reconnected.get("private_player_id"), "noah")
	assert_true(reconnected.get("show_last_place_zetty_hint", false))
	assert_false(_last_snapshot(transport, "ren").has("show_last_place_zetty_hint"))
	assert_false(_last_snapshot(transport, "viewer").has("show_last_place_zetty_hint"))
	assert_false(host_snapshots[-1].has("show_last_place_zetty_hint"))

	assert_eq(runtime.reset_for_rematch(), OK)
	assert_false(_last_snapshot(transport, "noah-restored").has("show_last_place_zetty_hint"))
	assert_eq(runtime.update_lobby_setting(&"victory_mode", GameTypes.VictoryMode.ROUND_WIN_RACE), &"")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	_publish_completed_result(runtime, {&"host": [1000, 10], &"noah": [4, 1], &"ren": [45, 1]})
	assert_true(_last_snapshot(transport, "noah-restored").get("show_last_place_zetty_hint", false))
	assert_true(_last_snapshot(transport, "ren").get("show_last_place_zetty_hint", false),
		"A tied last-place player qualifies on round wins even with a higher match score")
	assert_false(_last_snapshot(transport, "viewer").has("show_last_place_zetty_hint"))
	assert_false(host_snapshots[-1].has("show_last_place_zetty_hint"))
	runtime.close()


func test_last_place_zetty_hint_uses_bot_scores_and_skips_unscored_finishes() -> void:
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"))
	var host_snapshots: Array[Dictionary] = []
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): host_snapshots.append(snapshot))
	assert_eq(runtime.start_host("ws://127.0.0.1:8080", "Mira"), OK)
	transport.lobby_created.emit("ABC234")
	_connect_peer(transport, "noah", "active")
	assert_eq(runtime.add_bot(), &"")
	_ready_lobby_guests(runtime)
	assert_eq(runtime.start_match(), OK)
	_publish_completed_result(runtime, {&"host": [1000, 6], &"noah": [80, 2], &"bot-1": [4, 0]})
	assert_false(_last_snapshot(transport, "noah").has("show_last_place_zetty_hint"))
	assert_false(host_snapshots[-1].has("show_last_place_zetty_hint"))

	assert_eq(runtime.start_rematch(), OK)
	var guest_last := {&"host": [1000, 6], &"noah": [4, 0], &"bot-1": [80, 2]}
	_publish_completed_result(runtime, guest_last, "forfeit")
	assert_false(_last_snapshot(transport, "noah").has("show_last_place_zetty_hint"))
	assert_eq(runtime.start_rematch(), OK)
	_publish_completed_result(runtime, guest_last)
	assert_true(_last_snapshot(transport, "noah").get("show_last_place_zetty_hint", false))
	runtime.close()


func _publish_completed_result(runtime: RuntimeGameSession, rankings: Dictionary, reason := "victory_target") -> void:
	var state: MatchState = runtime._controller.state
	for player_id: StringName in rankings:
		var player: PlayerState = state.players[player_id]
		player.match_score = rankings[player_id][0]
		player.round_wins = rankings[player_id][1]
	state.match_complete = true
	state.phase = GameTypes.Phase.COMPLETE
	state.winner_id = &"host"
	state.end_reason = reason
	runtime._host_session.publish_state_change([])


func _transport_heartbeat(transport: RuntimeTransport, timestamp: int) -> void:
	transport.inject_message("peer-one", preload("res://src/network/game_protocol.gd").encode({
		"v": 1, "kind": "heartbeat_ack", "message_id": "ack-%d" % timestamp,
		"match_id": "shift-match", "sender_id": "peer-one",
		"payload": {"timestamp_msec": timestamp},
	}))


func test_ability_catalog_projects_card_text_timing_schema_and_fixed_context() -> void:
	var definitions: Array = []
	for definition in AbilityCatalog.manipulation_definitions(1):
		definitions.append({
			"id": str(definition.id), "timing": definition.timing,
			"tags": definition.tags, "effect_id": str(definition.effect_id),
			"effect_parameters": definition.effect_parameters,
			"choice_schema": definition.choice_schema,
			"display_name": definition.display_name,
			"rules_text": definition.rules_text,
		})
	var runtime = RuntimeGameSession.new(RuntimeTransport.new(), Callable(self, "_now"))
	var catalog: Dictionary = runtime._ability_catalog(definitions)

	assert_eq(catalog.size(), 17)
	assert_eq(catalog.context_exchange.label, "Context Exchange")
	assert_true(catalog.context_exchange.rules_text.contains("Swap the contexts"))
	assert_eq(
		catalog.context_exchange.timing,
		preload("res://src/core/abilities/ability_definition.gd").Timing.HAND_MANIPULATION
	)
	assert_eq(catalog.context_exchange.choice_schema.steps[0].kind, "full_card")
	assert_eq(catalog.context_exchange.context_emblem, -1)
	assert_eq(catalog.flourish_infusion.context_emblem, 1)


func test_join_runtime_uses_assigned_peer_id_for_authoritative_commands() -> void:
	var transport := RuntimeTransport.new()
	var runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	assert_eq(runtime.start_join(
		"ws://127.0.0.1:8080", "abc234", "active", "Noah"
	), OK)
	assert_eq(runtime.update_lobby_setting(&"ability_deck_recipe", {"mirror_rank": 20}), &"host_only")
	assert_eq(transport.joined, {
		"url": "ws://127.0.0.1:8080", "code": "ABC234", "role": "active",
		"display_name": "Noah", "reconnect_player_id": "",
	})
	transport.join_status.emit("approved", {
		"peer_id": "peer-one", "role": "active", "display_name": "Noah",
	})
	transport.peer_connected.emit("host")
	assert_eq(runtime.submit_command("ready-guest", {
		"command_id": "ready-guest-command",
		"kind": "set_lobby_ready",
		"payload": {"ready": true},
	}), OK)
	var outbound = transport.sent[-1]
	var decoded = preload("res://src/network/game_protocol.gd").decode(outbound.bytes)
	assert_true(decoded.ok)
	assert_eq(decoded.envelope.sender_id, "peer-one")
	assert_eq(decoded.envelope.payload.player_id, "peer-one")
	runtime.close()


func test_direct_failure_reports_whether_relay_fallback_was_available() -> void:
	var transport := RuntimeTransport.new()
	var runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	var failures: Array[String] = []
	runtime.session_failed.connect(func(reason: String): failures.append(reason))
	assert_eq(runtime.start_join(
		"ws://127.0.0.1:8080", "ABC234", "active", "Noah"
	), OK)

	transport.transport_failed.emit("direct_connection_failed")
	assert_eq(failures, ["relay_unavailable"])
	runtime.close()

	transport = RuntimeTransport.new()
	transport.relay_fallback = true
	runtime = RuntimeGameSession.new(transport, Callable(self, "_now"))
	failures.clear()
	runtime.session_failed.connect(func(reason: String): failures.append(reason))
	assert_eq(runtime.start_join(
		"ws://127.0.0.1:8080", "ABC234", "active", "Noah"
	), OK)
	transport.transport_failed.emit("direct_connection_failed")
	assert_eq(failures, ["direct_connection_failed"])
	runtime.close()


func test_joining_the_same_room_from_a_fresh_session_reclaims_the_guest_seat() -> void:
	var store := ReconnectStore.new("user://runtime-rejoin-from-menu-test.json")
	store.clear()
	assert_eq(store.save("ABC234", &"original-guest", "saved-seat-token", 31_000), OK)
	var transport := RuntimeTransport.new()
	var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"), store)
	var states: Array[String] = []
	var snapshots: Array[Dictionary] = []
	runtime.connection_state_changed.connect(func(state: Dictionary): states.append(str(state.status)))
	runtime.snapshot_applied.connect(func(snapshot: Dictionary, _sequence: int): snapshots.append(snapshot))
	assert_eq(runtime.start_join("ws://127.0.0.1:8080", "abc234", "active", "Noah", "avatar_5"), OK)
	assert_eq(states[-1], "reconnecting")
	assert_eq(transport.joined.reconnect_player_id, "original-guest")
	assert_true(store.verify("ABC234", &"original-guest", "saved-seat-token", _now()))
	transport.join_status.emit("approved", {
		"peer_id": "replacement-route", "role": "active", "reconnect_player_id": "original-guest",
	})
	transport.peer_connected.emit("host")
	if transport.sent.is_empty():
		assert_true(false, "The guest should send its saved token before using the new route")
		runtime.close()
		store.clear()
		return
	var reconnect := GameProtocol.decode(transport.sent[-1].bytes).envelope
	assert_eq(reconnect.sender_id, "original-guest")
	assert_eq(reconnect.payload.kind, "reconnect")
	assert_eq(reconnect.payload.payload.token, "saved-seat-token")
	transport.inject_message("host", GameProtocol.encode({
		"v": 1, "kind": "command_result", "message_id": "reclaim-result",
		"match_id": "shift-match", "sender_id": "host",
		"payload": {"request_message_id": "runtime-reconnect-message", "accepted": true, "error_code": ""},
	}))
	assert_eq(states[-1], "connected")
	transport.clear_sent()
	transport.inject_message("host", GameProtocol.encode({
		"v": 1, "kind": "snapshot", "message_id": "reclaimed-match",
		"match_id": "shift-match", "sender_id": "host",
		"payload": {"sequence": 12, "state": {
			"screen_id": "match", "match_started": true, "private_player_id": "original-guest",
			"phase": GameTypes.Phase.HAND_PLAY, "round_number": 4,
			"private_connection": {"reconnect_token": "rotated-token"},
			"lobby_settings": {"match_started": true, "reconnect_grace_msec": 30_000},
		}},
	}))
	assert_eq(snapshots[-1].screen_id, "match")
	assert_eq(snapshots[-1].private_player_id, "original-guest")
	assert_eq(snapshots[-1].round_number, 4)
	assert_true(transport.sent.is_empty(), "Reclaiming an existing seat keeps its avatar")
	assert_true(store.verify("ABC234", &"original-guest", "rotated-token", _now()))
	runtime.close()
	store.clear()


func test_spectator_another_room_and_expired_records_join_without_reclaiming_a_seat() -> void:
	var store := ReconnectStore.new("user://runtime-rejoin-fresh-join-test.json")
	for entry in [
		["ABC234", "spectator", 31_000], ["XYZ789", "active", 31_000], ["ABC234", "active", 500],
	]:
		assert_eq(store.save("ABC234", &"original-guest", "saved-seat-token", entry[2]), OK)
		var transport := RuntimeTransport.new()
		var runtime := RuntimeGameSession.new(transport, Callable(self, "_now"), store)
		assert_eq(runtime.start_join("ws://127.0.0.1:8080", entry[0], entry[1], "Noah"), OK)
		assert_eq(transport.joined.reconnect_player_id, "")
		runtime.close()
	store.clear()


func test_retry_uses_saved_player_identity_and_reconnect_token() -> void:
	var store = preload("res://src/network/reconnect_store.gd").new(
		"user://runtime-session-reconnect-test.json"
	)
	store.clear()
	var first := RuntimeTransport.new()
	var second := RuntimeTransport.new()
	var replacements: Array = [second]
	var runtime = RuntimeGameSession.new(
		first, Callable(self, "_now"), store,
		func(): return replacements.pop_front()
	)
	var connections: Array[String] = []
	runtime.connection_state_changed.connect(func(state: Dictionary):
		connections.append(str(state.status))
	)
	assert_eq(runtime.start_join(
		"ws://127.0.0.1:8080", "ABC234", "active", "Noah"
	), OK)
	first.join_status.emit("approved", {
		"peer_id": "old-player", "role": "active", "display_name": "Noah",
	})
	first.peer_connected.emit("host")
	var snapshot_envelope := {
		"v": 1, "kind": "snapshot", "message_id": "host-snapshot",
		"match_id": "shift-match", "sender_id": "host",
		"payload": {"sequence": 0, "state": {
			"match_complete": false,
			"private_connection": {"reconnect_token": "secret-token"},
			"lobby_settings": {"reconnect_grace_msec": 30000},
		}},
	}
	first.inject_message(
		"host", preload("res://src/network/game_protocol.gd").encode(snapshot_envelope)
	)
	first.peer_disconnected.emit("host", "connection_lost")
	assert_eq(runtime.retry_connection(), OK)
	assert_eq(runtime.retry_connection(), ERR_BUSY)
	assert_eq(second.joined.reconnect_player_id, "old-player")
	second.join_status.emit("approved", {
		"peer_id": "new-route", "role": "active", "display_name": "Noah",
		"reconnect_player_id": "old-player",
	})
	second.peer_connected.emit("host")
	var reconnect_message = preload("res://src/network/game_protocol.gd").decode(
		second.sent[-1].bytes
	)
	assert_true(reconnect_message.ok)
	assert_eq(reconnect_message.envelope.sender_id, "old-player")
	assert_eq(reconnect_message.envelope.payload.kind, "reconnect")
	assert_eq(reconnect_message.envelope.payload.payload.token, "secret-token")
	second.inject_message("host", preload("res://src/network/game_protocol.gd").encode({
		"v": 1, "kind": "command_result", "message_id": "host-result",
		"match_id": "shift-match", "sender_id": "host",
		"payload": {
			"request_message_id": "runtime-reconnect-message",
			"accepted": true, "error_code": "",
		},
	}))
	assert_eq(connections[-1], "connected")
	runtime.close()
	store.clear()


func _now() -> int:
	return 1000
