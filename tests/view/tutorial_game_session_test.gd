extends "res://tests/test_case.gd"

const Tutorial := preload("res://src/view/app/tutorial_game_session.gd")
const Command := preload("res://src/core/commands/game_command.gd")
const Types := preload("res://src/core/common/game_types.gd")
const Events := preload("res://src/core/events/domain_event.gd")

var _session: Tutorial
var _command_id := 0
var _now := 0


func test_tutorial_plays_three_fixed_rounds_through_the_match_controller() -> void:
	_session = Tutorial.new()
	_session.start()
	_now = Time.get_ticks_msec()
	var state = _session._controller.state
	var player: PlayerState = state.players[&"host"]
	assert_eq(state.seat_order, [&"host", &"mika"])
	assert_eq(state.phase, Types.Phase.MAIN_1)
	assert_eq(state.phase_deadline_msec, -1)
	assert_false(_send(&"set_ready", {"ready": true}).accepted)
	var intro: String = _session._current_lesson().body
	for rule in ["Round-Win Race", "win three rounds", "Score Race", "highest and lowest final hand scores"]:
		assert_true(rule in intro, "The opening lesson should explain %s" % rule)
	_session.advance_lesson()
	for topic in [&"hand", &"clock", &"piles", &"scoring"]:
		var lesson: Dictionary = _session._current_lesson()
		assert_eq(lesson.get("spotlight"), topic)
		if topic == &"clock":
			assert_true(lesson.body.contains("top half matches an active context"))
		_session.advance_lesson()
	var example := _session._current_lesson()
	assert_eq(example.title, "How context hands score")
	for rule in ["both halves", "inactive contexts", "5 blue and 4 green halves, plus 1 red half",
		"Five Ascent", "Four Renaissance", "One Full Cycle", "highest base multiplier", "×1.875"]:
		assert_true(rule in example.body, "The worked example should explain %s" % rule)
	_session.advance_lesson()
	var controls_lesson: String = _session._current_lesson().body
	assert_true(controls_lesson.contains("scroll") and controls_lesson.contains("round scores"))
	_read_steps()
	assert_eq(_session._current_lesson().title, "Open Rules & Cards")
	var reference_table := await _mount_tutorial_table()
	var help: Button = reference_table.get_node("HelpButton")
	_assert_spotlight_at(reference_table, help.get_global_rect())
	reference_table.queue_free()
	await Engine.get_main_loop().process_frame
	_session.advance_lesson(true)
	_read_steps()

	await _check_field_spotlight()
	_play(&"rise_ascendancy")
	_read_steps()
	_ready_up()
	_read_steps()
	await _flip_tutorial_card()
	_submit_hand([_pick(0, 0), _pick(1, 1)])
	assert_eq(player.provisional_score.base_value, 16)
	assert_eq(player.locked_context.category_id, &"all_contexts_1")
	assert_eq(player.provisional_score.final_score > 16, true)
	_read_steps()
	await _check_score_reveal_stays_bright()
	_ready_up()
	assert_eq(player.round_wins, 1)

	await _check_draw_spotlight()
	_send(&"set_replenishment_request", {"request": {0: 4}})
	assert_false(_send(&"set_ready", {"ready": true}).accepted)
	_draw({1: 4})
	_play(&"momentary_lock", "mika")
	_ready_up()
	_manipulate(&"mirror_rank", 2)
	var three_of_a_kind := [_pick(2, 0)]
	for card in player.hand:
		if card.card_id not in _session._opening_cards:
			three_of_a_kind.append({"card_id": str(card.card_id), "half_index": 0})
	_submit_hand(three_of_a_kind)
	assert_eq(player.provisional_score.base_value, 9)
	assert_eq(player.locked_context.category_id, &"flourish_6")
	_read_steps()
	_ready_up()
	assert_eq(player.round_wins, 2)
	assert_eq(state.phase, Types.Phase.END)
	assert_eq(player.ability_hand.size(), 3)
	_require(&"choose_ability_discards", {"copy_ids": [str(player.ability_hand[0].copy_id)]})
	_run_bot()
	assert_eq(player.ability_hand.size(), 2)

	_draw({0: 1, 2: 5})
	assert_eq(player.ability_hand.size(), 5)
	_ready_up()
	var suit_lesson: String = _session._current_lesson().body
	assert_true(suit_lesson.contains("suit clock") and suit_lesson.contains("Mountain → Cloud → Sea → Mountain"))
	await _check_suit_spotlight()
	_manipulate(&"suit_imprint", 4, 0)
	assert_eq(_session._current_lesson().title, "Submit a straight")
	var joker_pick := {}
	for card in player.hand:
		for index in 2:
			if card.half_at(index).is_joker():
				assert_eq(card.half_at(index).effective_context(), Types.Context.FALL)
				assert_true(index == 0 or card.first.effective_context() != Types.Context.FALL,
					"The newly drawn Joker should already face up when the straight lesson starts")
				joker_pick = {"card_id": str(card.card_id), "half_index": index}
	assert_false(joker_pick.is_empty())
	var joker_target: Dictionary = _session._tutorial_hand_targets(_session._current_lesson())[joker_pick.card_id][0]
	assert_eq(joker_target.joker, {"half_index": joker_pick.half_index, "context": Types.Context.FALL, "rank": 9})
	var joker_choice := {
		"half_index": joker_pick.half_index, "context": Types.Context.FALL, "suit": Types.Suit.MOUNTAIN, "rank": 1,
	}
	joker_pick["joker_choices"] = [joker_choice]
	var straight := [_pick(3, 0), _pick(4, 0), _pick(5, 0), joker_pick]
	_require(&"stage_hand", {"cards": straight})
	assert_eq(_send(&"lock_hand", {}).error_code, &"follow_the_tutorial_prompt")
	joker_choice.rank = 9
	_submit_hand(straight)
	assert_eq(player.locked_normal.category_id, &"straight_4")
	assert_eq(player.provisional_score.base_value, 25)
	assert_true(str(player.locked_context.category_id).begins_with("rise_fall_"))
	var before: int = player.provisional_score.final_score
	var target_lesson: Dictionary = _session._current_lesson()
	assert_eq(target_lesson.title, "Choose an ability target")
	assert_true(target_lesson.body.contains("Left-click the same card to target yourself"))
	assert_true(target_lesson.body.contains("click an opponent’s portrait"))
	_read_steps()
	await _check_buff_target_spotlight()
	_play(&"two_context_buff", "host")
	assert_true(player.provisional_score.final_score > before)
	_read_steps()
	_ready_up()
	assert_eq(state.phase, Types.Phase.COMPLETE)
	assert_eq(state.winner_id, &"host")
	assert_eq(player.round_wins, 3)
	assert_true(_session._current_lesson().is_empty())
	_session.close()
	_session = null


func _flip_tutorial_card() -> void:
	var step := _session._step
	var card_id := _session._opening_cards[1]
	_session.advance_lesson()
	_session.complete_card_flip(_session._opening_cards[0], 1)
	assert_eq(_session._step, step)
	assert_false(_send(&"lock_hand", {}).accepted)
	var scene := preload("res://src/view/match/match_screen.tscn")
	var table = scene.instantiate()
	Engine.get_main_loop().root.add_child(table)
	var render_snapshot := func(snapshot: Dictionary, _sequence: int): table.render(snapshot)
	_session.snapshot_applied.connect(render_snapshot)
	table.intent_requested.connect(func(kind: StringName, payload: Dictionary):
		if kind == &"tutorial_flip":
			_session.complete_card_flip(StringName(payload.card_id), int(payload.top_half))
	)
	_session._publish()
	assert_false(table.get_node("Tutorial/Margin/Content/Next").visible)
	var controls = table.get_node("PhaseControls")
	controls.sort_hand(Types.Context.RISE)
	assert_eq(_session._step, step)
	assert_false(controls.card_widget(card_id).orientation_flipped)
	await _layout_tutorial()
	var message: RichTextLabel = table.get_node("Tutorial/Margin/Content/Action")
	var sorted_index: int = controls.local_hand_order().find(card_id)
	assert_true(message.get_parsed_text().contains("card %d" % (sorted_index + 1)))
	var moved_index := 0 if sorted_index != 0 else 5
	controls.reorder_hand(card_id, moved_index)
	await _layout_tutorial()
	assert_true(message.get_parsed_text().contains("card %d" % (moved_index + 1)))
	_assert_spotlight_at(table, controls.card_widget(card_id).get_global_rect(), 2)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	controls.card_widget(card_id)._gui_input(click)
	assert_eq(_session._step, step + 1)
	assert_true(controls.card_widget(card_id).orientation_flipped)
	var first_card_id := _session._opening_cards[0]
	controls.click_card(first_card_id)
	await _layout_tutorial()
	_assert_spotlight_at(table, controls.card_widget(first_card_id).get_global_rect(), 3)
	_assert_spotlight_at(table, controls.card_widget(card_id).get_global_rect(), 3)
	controls.click_card(card_id)
	await _layout_tutorial()
	var submit: Button = controls.get_node("HandPlayControls/ActionRow/SubmitButton")
	_assert_spotlight_at(table, submit.get_global_rect(), 4)
	_assert_spotlight_at(table, controls.card_widget(first_card_id).get_global_rect(), 4)
	_assert_spotlight_at(table, controls.card_widget(card_id).get_global_rect(), 4)
	_session.snapshot_applied.disconnect(render_snapshot)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _check_field_spotlight() -> void:
	var table := await _mount_tutorial_table()
	var spotlight := table.get_node_or_null("TutorialSpotlight") as ColorRect
	assert_true(spotlight != null, "The guided ability should have a dedicated spotlight")
	if spotlight != null:
		var copy_id := StringName(_ability_id(&"rise_ascendancy"))
		var panel: AbilityPanel = table.get_node("AbilityPanel")
		_assert_spotlight_at(table, panel.ability_focus_rect(copy_id))
		var instructions: RichTextLabel = table.get_node("Tutorial/Margin/Content/Action")
		assert_true(instructions.get_parsed_text().begins_with("Right-click"))
		panel.ability_primed.emit(copy_id, panel._abilities[copy_id])
		await _layout_tutorial()
		assert_true(instructions.get_parsed_text().begins_with("Left-click"))
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _check_draw_spotlight() -> void:
	var table := await _mount_tutorial_table()
	var controls: PhaseControls = table.get_node("PhaseControls")
	var quantity := controls.draw_quantity_button(Types.Context.FLOURISH, 4)
	_assert_spotlight_at(table, quantity.get_global_rect())
	quantity.pressed.emit()
	await _layout_tutorial()
	var ready: Button = controls.get_node("StartControls/ReadyButton")
	assert_false(ready.disabled)
	_assert_spotlight_at(table, ready.get_global_rect())
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _check_score_reveal_stays_bright() -> void:
	var table := await _mount_tutorial_table()
	var reveal: Control = table.get_node("RoundReveal")
	var spotlight: ColorRect = table.get_node("TutorialSpotlight")
	var material := spotlight.material as ShaderMaterial
	assert_true(reveal.visible)
	assert_eq(material.get_shader_parameter("region_count"), 2)
	var center := (spotlight.get_global_transform().affine_inverse() * reveal.get_global_rect().get_center()) / spotlight.size
	var regions: PackedVector4Array = material.get_shader_parameter("focus_regions")
	var lit := false
	for region in regions:
		if Rect2(Vector2(region.x, region.y), Vector2(region.z - region.x, region.w - region.y)).has_point(center):
			lit = true
	assert_true(lit, "The score animation should stay undimmed while Ready is highlighted")
	reveal._inspect_player("host")
	await _layout_tutorial()
	assert_eq(material.get_shader_parameter("region_count"), 1)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _check_suit_spotlight() -> void:
	var table := await _mount_tutorial_table()
	var panel: AbilityPanel = table.get_node("AbilityPanel")
	var controls: PhaseControls = table.get_node("PhaseControls")
	var targeting: TargetingOverlay = table.get_node("TargetingOverlay")
	var suit_clock: Control = table.get_node("TableScenery/SuitClock")
	var copy_id := StringName(_ability_id(&"suit_imprint"))
	panel.open_drawer()
	await _layout_tutorial()
	_assert_spotlight_at(table, suit_clock.get_global_rect(), 3)
	_assert_spotlight_at(table, panel.ability_focus_rect(copy_id), 3)
	panel.activate_ability(copy_id)
	await _layout_tutorial()
	var target := _session._opening_cards[4]
	_assert_spotlight_at(table, controls.card_widget(target).get_global_rect(), 3)
	targeting.select_value(str(target))
	await _layout_tutorial()
	var mountain := targeting.option_button(Types.Suit.MOUNTAIN)
	assert_true(mountain != null)
	if mountain != null:
		_assert_spotlight_at(table, mountain.get_global_rect(), 3)
		_assert_spotlight_at(table, suit_clock.get_global_rect(), 3)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _check_buff_target_spotlight() -> void:
	var table := await _mount_tutorial_table()
	var panel: AbilityPanel = table.get_node("AbilityPanel")
	var copy_id := StringName(_ability_id(&"two_context_buff"))
	panel.open_drawer()
	await _layout_tutorial()
	panel.activate_ability(copy_id)
	await _layout_tutorial()
	var instructions: RichTextLabel = table.get_node("Tutorial/Margin/Content/Action")
	assert_eq(instructions.get_parsed_text(), "Left-click Two Context Buff to play it on yourself.")
	var reveal = table.get_node("RoundReveal")
	var expected_regions := 2 if reveal.is_presenting_score() else 1
	_assert_spotlight_at(table, panel.ability_focus_rect(copy_id), expected_regions)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _mount_tutorial_table() -> MatchScreen:
	var table := preload("res://src/view/match/match_screen.tscn").instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	var render_snapshot := func(snapshot: Dictionary, _sequence: int): table.render(snapshot)
	_session.snapshot_applied.connect(render_snapshot)
	_session._publish()
	_session.snapshot_applied.disconnect(render_snapshot)
	await _layout_tutorial()
	return table


func _layout_tutorial() -> void:
	await Engine.get_main_loop().process_frame
	await Engine.get_main_loop().process_frame


func _assert_spotlight_at(table: MatchScreen, target: Rect2, expected_count := 1) -> void:
	var spotlight: ColorRect = table.get_node("TutorialSpotlight")
	var material := spotlight.material as ShaderMaterial
	assert_true(spotlight.visible)
	assert_true(material.get_shader_parameter("dim_strength") > 0.65)
	var count: int = material.get_shader_parameter("region_count")
	assert_eq(count, expected_count)
	var regions: PackedVector4Array = material.get_shader_parameter("focus_regions")
	var center := (spotlight.get_global_transform().affine_inverse() * target.get_center()) / spotlight.size
	assert_true(Array(regions).slice(0, count).any(func(region: Vector4):
		return Rect2(Vector2(region.x, region.y), Vector2(region.z - region.x, region.w - region.y)).has_point(center)
	))


func _read_steps() -> void:
	while _session._current_lesson().get("command", &"") == &"":
		var step := _session._step
		_session.advance_lesson()
		if _session._step == step:
			break


func _ready_up() -> void:
	_run_bot()
	_require(&"set_ready", {"ready": true})


func _draw(request: Dictionary) -> void:
	_require(&"set_replenishment_request", {"request": request})
	_ready_up()


func _play(id: StringName, target := "") -> void:
	var payload := {"copy_id": _ability_id(id), "target_player_id": target}
	if not target.is_empty():
		payload["choices"] = {"target_player_id": [target]}
	_require(&"play_public_ability", payload)


func _manipulate(id: StringName, card_index: int, suit := -1) -> void:
	_require(&"stage_manipulation", {"copy_id": _ability_id(id)})
	var choices := {"cards": [str(_session._opening_cards[card_index])]}
	if suit >= 0:
		choices["suit"] = [suit]
	_require(&"commit_manipulation", {"choices": choices})


func _pick(index: int, half_index: int) -> Dictionary:
	return {"card_id": str(_session._opening_cards[index]), "half_index": half_index}


func _submit_hand(picks: Array) -> void:
	_require(&"stage_hand", {"cards": picks})
	_require(&"lock_hand", {})
	_require(&"unlock_hand", {})
	_run_bot()
	_require(&"lock_hand", {})


func _ability_id(id: StringName) -> String:
	for card in _session._controller.state.players[&"host"].ability_hand:
		if card.definition.id == id:
			return str(card.copy_id)
	assert_true(false, "Missing ability %s" % id)
	return ""


func _run_bot() -> void:
	_now += 3_000
	var events: Array[Events] = []
	_session._play_bot(&"mika", _now, events)


func _require(kind: StringName, payload: Dictionary) -> void:
	var result = _send(kind, payload)
	assert_true(result.accepted, "%s %s failed at lesson %d: %s" % [kind, payload, _session._step + 1, result.error_code])


func _send(kind: StringName, payload: Dictionary):
	_command_id += 1
	return _session._submit_player_command(
		Command.new(StringName("test-%d" % _command_id), &"host", kind, payload),
		_now
	)
