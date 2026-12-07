extends "res://tests/test_case.gd"

const MATCH := preload("res://src/view/match/match_screen.tscn")
const Catalog := preload("res://src/core/abilities/ability_catalog.gd")
const Lessons := preload("res://src/view/app/tutorial_lesson.gd")


func test_suit_imprint_accepts_only_the_guided_card_and_suit_without_dimming_the_score() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	var intents: Array = []
	table.intent_requested.connect(func(kind, payload): intents.append([kind, payload]))
	table.render({
		"phase": GameTypes.Phase.HAND_PLAY, "round_number": 3, "active_context": GameTypes.Context.RISE,
		"private_player_id": "host", "is_tutorial": true, "private_hand": [_card("one"), _card("two")],
		"players": [{"player_id": "host", "active": true, "seat_index": 0}],
		"ability_catalog": Catalog.public_catalog({}),
		"private_abilities": [{"copy_id": "imprint", "ability_id": "suit_imprint", "legal": true}],
		"tutorial": {
			"step": 1, "total": 1, "title": "Suit Imprint", "body": "Choose the Mountain suit.", "show_next": false,
			"ability": {"copy_id": &"imprint", "name": "Suit Imprint", "card_id": &"two", "suit": GameTypes.Suit.MOUNTAIN},
		},
	})
	var panel: AbilityPanel = table.get_node("AbilityPanel")
	panel.open_drawer()
	await _layout()
	var lesson_body: RichTextLabel = table.get_node("Tutorial/Margin/Content/Body")
	assert_eq(lesson_body.tooltip_text, "")
	assert_eq(lesson_body.accessibility_name, "Choose the Mountain suit.")
	var ability := panel.draw_destination(&"imprint")
	_click(ability, MOUSE_BUTTON_RIGHT)
	await _layout()
	var overlay: TargetingOverlay = table.get_node("TargetingOverlay")
	assert_true(overlay.visible)
	var controls: PhaseControls = table.get_node("PhaseControls")
	var score: Control = controls.get_node("HandPlayControls/Preview")
	assert_true(_is_lit(table.get_node("TutorialSpotlight"), score))
	assert_true(_is_lit(table.get_node("AbilityFocus"), score))
	_click(table.get_node("MenuButton"))
	assert_false(table.get_node("MatchMenu").visible)
	_click(controls.card_widget(&"one"))
	assert_true(overlay.hand_choice_values().is_empty(), "A different card must not become the ability target")
	if overlay.visible and overlay.hand_choice_values().is_empty():
		_click(controls.card_widget(&"two"))
		await _layout()
		var prompt: RichTextLabel = table.get_node("Tutorial/Margin/Content/Action")
		assert_eq(prompt.tooltip_text, "")
		assert_eq(prompt.accessibility_name, "Choose Mountain.")
		var cloud := overlay.option_button(GameTypes.Suit.CLOUD)
		assert_true(cloud != null)
		if cloud != null:
			_click(cloud)
			assert_true(overlay.visible, "Cloud must not commit the tutorial ability")
		if overlay.visible:
			_click(overlay.option_button(GameTypes.Suit.MOUNTAIN))
			assert_false(overlay.visible)
			assert_eq(intents.back(), [&"commit_manipulation", {"choices": {"cards": [&"two"], "suit": [0]}}])
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_joker_straight_only_offers_the_required_rank() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	var joker := _half(GameTypes.Context.FALL, 1)
	joker.merge({"kind": 1, "joker_context": GameTypes.Context.FALL, "joker_suit": 0, "joker_rank": 1}, true)
	table.render({
		"phase": GameTypes.Phase.HAND_PLAY, "round_number": 3, "active_context": GameTypes.Context.FALL,
		"private_player_id": "host", "is_tutorial": true,
		"private_hand": [{"card_id": "joker", "first": joker, "second": _half(0, 7)}],
		"players": [{"player_id": "host", "active": true, "seat_index": 0}],
		"tutorial": {
			"step": 1, "total": 1, "title": "Submit a straight", "body": "", "show_next": false,
			"command": CommandKinds.LOCK_HAND, "hand_size": 1,
			"hand_targets": {&"joker": [{"half_index": 0, "required": true, "joker": {"half_index": 0, "rank": 9}}]},
		},
	})
	await _layout()
	var controls: PhaseControls = table.get_node("PhaseControls")
	var card := controls.card_widget(&"joker") as CardWidget
	var ranks := card.joker_rank_picker(0)
	for index in ranks.item_count:
		assert_eq(ranks.is_item_disabled(index), index != 9)
	var guide := table.get_node("Tutorial")
	assert_true(guide.allows_click(ranks))
	assert_false(guide.allows_click(card.joker_choice_button(0, &"suit", 1)))
	assert_true(_is_lit(table.get_node("TutorialSpotlight"), ranks))
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_tutorial_panel_shrinks_from_the_context_example_to_turn_and_sort() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	var model := {
		"round_number": 1, "is_tutorial": true, "private_player_id": "host",
		"players": [{"player_id": "host", "active": true, "seat_index": 0}],
	}
	var guide: Control = table.get_node("Tutorial")
	var next: Button = guide.get_node("Margin/Content/Next")
	var scoring_index := Lessons.STEPS.find_custom(func(lesson: Dictionary): return lesson.title == "How context hands score")
	var scoring: Dictionary = Lessons.STEPS[scoring_index]
	model.phase = scoring.phase
	model.tutorial = scoring.merged({"step": scoring_index + 1, "total": Lessons.STEPS.size(), "show_next": true})
	table.render(model)
	await _layout()
	var scoring_height := guide.size.y
	var guide_width := guide.size.x

	var sorting_index := Lessons.STEPS.find_custom(func(lesson: Dictionary): return lesson.title == "Turn and sort cards")
	var sorting: Dictionary = Lessons.STEPS[sorting_index]
	model.phase = sorting.phase
	model.tutorial = sorting.merged({"step": sorting_index + 1, "total": Lessons.STEPS.size(), "show_next": true})
	table.render(model)
	await _layout()
	assert_eq(guide.size.x, guide_width)
	assert_true(guide.size.y < scoring_height, "The shorter lesson should shrink the tutorial panel")
	assert_true(guide.size.y - guide.get_combined_minimum_size().y < 1.0,
		"The panel should fit the current lesson without excess height")
	assert_true(guide.get_global_rect().end.y - next.get_global_rect().end.y < 20.0,
		"Only the panel margin should remain below Next")
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_history_lesson_keeps_the_drawer_in_front_and_next_accessible() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	var model := {
		"phase": GameTypes.Phase.MAIN_2, "round_number": 3, "is_tutorial": true,
		"private_player_id": "host", "players": [{"player_id": "host", "active": true, "seat_index": 0}],
		"tutorial": {"step": 1, "total": 2, "title": "Review the history",
			"body": "Open History to review this round.", "show_next": true, "spotlight": &"history"},
	}
	table.render(model)
	await _layout()
	var guide: Control = table.get_node("Tutorial")
	var history: Control = table.get_node("AbilityHistory")
	var toggle: Button = history.get_node("Toggle")
	var drawer: Control = history.get_node("Drawer")
	var original_position := guide.position
	var original_layer := drawer.z_index
	_click(toggle)
	await _layout()
	assert_true(drawer.visible)
	assert_true(drawer.z_index + history.z_index > guide.z_index)
	assert_false(drawer.get_global_rect().intersects(guide.get_global_rect()))
	var intents: Array[StringName] = []
	table.intent_requested.connect(func(kind: StringName, _payload: Dictionary): intents.append(kind))
	_click(guide.get_node("Margin/Content/Next"))
	assert_true(&"tutorial_next" in intents)

	model.tutorial = {"step": 2, "total": 2, "title": "Finish the tutorial", "body": "", "show_next": true}
	table.render(model)
	await _layout()
	assert_eq(guide.position, original_position)
	assert_eq(drawer.z_index, original_layer)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func _card(id: String) -> Dictionary:
	return {"card_id": id, "first": _half(0, 5), "second": _half(1, 9)}


func _half(context: int, rank: int) -> Dictionary:
	return {"effective_context": context, "effective_rank": rank, "effective_suit": 1, "kind": 0}


func _click(control: Control, button := MOUSE_BUTTON_LEFT) -> void:
	var viewport := control.get_viewport()
	var point := control.get_global_transform_with_canvas() * (control.size * 0.5)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	viewport.push_input(motion, true)
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = button
		event.pressed = pressed
		viewport.push_input(event, true)


func _layout() -> void:
	await Engine.get_main_loop().process_frame
	await Engine.get_main_loop().process_frame


func _is_lit(spotlight: ColorRect, control: Control) -> bool:
	var center := (spotlight.get_global_transform().affine_inverse() * control.get_global_rect().get_center()) / spotlight.size
	var regions: PackedVector4Array = spotlight.material.get_shader_parameter("focus_regions")
	for region in regions:
		if Rect2(Vector2(region.x, region.y), Vector2(region.z - region.x, region.w - region.y)).has_point(center):
			return true
	return false
