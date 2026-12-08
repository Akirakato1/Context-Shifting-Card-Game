extends "res://tests/test_case.gd"

const MATCH := preload("res://src/view/match/match_screen.tscn")
const TableScenery := preload("res://src/view/match/table_scenery.gd")


func test_tomato_toggle_aligns_with_the_dashboard_and_dims_when_off() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	table.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	var toggle := table.get_node("TomatoToggle") as Button
	var suit := table.get_node("TableScenery/SuitClock") as Control
	var history := table.get_node("AbilityHistory/Toggle") as Button
	var dashboard := table.get_node("SortControls") as Control
	var zetty := table.get_node("PracticeCompanion") as Control
	for display_size in [Vector2(1920, 1080), Vector2(1600, 900), Vector2(1600, 1000)]:
		table.size = display_size
		await Engine.get_main_loop().process_frame
		var bounds := toggle.get_global_rect()
		assert_true(is_equal_approx(bounds.position.y, suit.get_global_rect().position.y))
		assert_true(is_equal_approx(bounds.end.x, history.get_global_rect().end.x))
	assert_eq(toggle.z_index, dashboard.z_index)
	assert_true(toggle.z_index < zetty.z_index)
	var off := toggle.self_modulate
	toggle.button_pressed = true
	assert_true(off.get_luminance() < toggle.self_modulate.get_luminance())
	toggle.button_pressed = false
	assert_eq(toggle.self_modulate, off)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_tomato_mode_respects_table_controls_and_aims_by_face_crop() -> void:
	var table := MATCH.instantiate() as Control
	Engine.get_main_loop().root.add_child(table)
	table.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1920, 1080)
	table.render({
		"phase": GameTypes.Phase.HAND_PLAY, "round_number": 1, "private_player_id": "host",
		"private_hand": [], "private_abilities": [], "players": [
			{"player_id": "host", "name": "Host", "seat_index": 0, "active": true, "connected": true},
			{"player_id": "guest", "name": "Guest", "seat_index": 1, "active": true, "connected": true},
		],
	})
	await Engine.get_main_loop().process_frame
	var toggle := table.get_node_or_null("TomatoToggle") as Button
	assert_true(toggle != null, "Tomato mode needs a clock-side toggle")
	if toggle == null:
		table.queue_free()
		await Engine.get_main_loop().process_frame
		return
	var intents: Array[Dictionary] = []
	table.intent_requested.connect(func(kind: StringName, payload: Dictionary):
		if kind == &"throw_tomato":
			intents.append(payload))
	var viewport := table.get_viewport()
	var board_point := table.get_global_transform_with_canvas() * Vector2(580, 240)
	_click(viewport, board_point)
	assert_eq(intents.size(), 0)
	_click(viewport, toggle.get_global_rect().get_center())
	assert_true(toggle.button_pressed)
	_click(viewport, board_point)
	assert_eq(intents.size(), 1)
	if not intents.is_empty():
		assert_eq(intents[0].target_player_id, "")
		var flight: int = intents[0].get("flight_msec", 0)
		assert_true(flight > 200 and flight < 800)
	var portrait := table.get_node("TableLayer/TopSeat/Avatar/Portrait") as TextureRect
	_click(viewport, portrait.get_global_rect().get_center())
	assert_eq(intents.size(), 2)
	if intents.size() > 1:
		assert_eq(intents[1].target_player_id, "guest")
		assert_eq(intents[1].face_uv.size(), 2)
	_click(viewport, table.get_global_transform_with_canvas() * Vector2(800, 730))
	var menu := table.get_node("MenuButton") as Button
	_click(viewport, menu.get_global_rect().get_center())
	assert_true(table.get_node("MatchMenu").visible)
	_click(viewport, board_point)
	assert_eq(intents.size(), 2, "The dashboard, menu button, and open menu take priority")
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_incoming_tomatoes_remap_face_hits_and_leave_misses_on_the_board() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	table.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1920, 1080)
	table.render({
		"phase": GameTypes.Phase.HAND_PLAY, "round_number": 1, "private_player_id": "host",
		"private_hand": [], "private_abilities": [], "players": [
			{"player_id": "host", "seat_index": 0, "active": true},
			{"player_id": "guest-top", "seat_index": 1, "active": true},
			{"player_id": "guest-left", "seat_index": 2, "active": true},
			{"player_id": "guest-right", "seat_index": 3, "active": true},
		],
	})
	await Engine.get_main_loop().process_frame
	table.present_tomato_event({
		"source_player_id": "guest-left", "board_uv": [0.2, 0.2],
		"target_player_id": "host", "face_uv": [0.75, 0.25], "variant": 1, "flight_msec": 320,
	})
	table.present_tomato_event({
		"source_player_id": "guest-right", "board_uv": [0.1, 0.6],
		"target_player_id": "", "variant": 0, "flight_msec": 780,
	})
	table.present_tomato_event({
		"source_player_id": "host", "board_uv": [0.2, 0.2],
		"target_player_id": "", "variant": 0,
	})
	var tosses: Array = table.get_node("TomatoEffects").get("_throws")
	assert_eq(tosses.size(), 2, "Echoes of your own throw are ignored")
	if tosses.size() == 2:
		var board := table._tomato_board_rect()
		var camera_width := board.size.y * 16.0 / 9.0
		assert_true(tosses[0].first_person)
		assert_false(tosses[0].show_flight)
		assert_eq(tosses[0].pan, -0.85)
		assert_true(tosses[0].impact.is_equal_approx(
			board.get_center() + Vector2(camera_width * 0.25, -board.size.y * 0.25)
		))
		assert_false(tosses[1].first_person)
		assert_false(tosses[1].show_flight)
		assert_eq(tosses[1].pan, 0.85)
		assert_true(tosses[1].impact.is_equal_approx(board.size * Vector2(0.1, 0.6)))
		table.get_node("TomatoEffects")._process(0.33)
		assert_true(tosses[0].landed, "A short first-person hit lands using the thrower's duration")
		assert_false(tosses[1].landed)
		table.get_node("TomatoEffects")._process(0.46)
		assert_true(tosses[1].landed, "The remote miss keeps its longer flight duration")
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_first_person_splash_can_draw_over_a_hovered_field_effect() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	table.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1920, 1080)
	table.render({
		"phase": GameTypes.Phase.HAND_PLAY, "round_number": 1, "private_player_id": "host",
		"players": [{"player_id": "host", "seat_index": 0, "active": true},
			{"player_id": "guest", "seat_index": 1, "active": true}],
		"active_fields": [{"ability_id": "reverse_cycle", "persistent": true}],
	})
	await Engine.get_main_loop().process_frame
	var fields := table.get_node("Center/Fields/FieldScroll/FieldRows")
	var badge := fields.get_child(0) as Control
	var point := badge.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = point
	table.get_viewport().push_input(motion, true)
	assert_eq(table.get_viewport().gui_get_hovered_control(), badge)
	assert_true(badge.tooltip_text.is_empty())
	assert_false(badge.accessibility_name.is_empty())

	var board := table._tomato_board_rect()
	var uv := (point - board.position) / board.size
	var camera_size := Vector2(board.size.y * 16.0 / 9.0, board.size.y)
	var face_uv := (point - board.get_center()) / camera_size + Vector2.ONE * 0.5
	table.present_tomato_event({
		"source_player_id": "guest", "target_player_id": "host",
		"board_uv": [uv.x, uv.y], "face_uv": [face_uv.x, face_uv.y], "variant": 0,
	})
	var effects := table.get_node("TomatoEffects")
	var regions: Array[Rect2] = effects.get("_draw_regions")
	assert_true(regions.any(func(region: Rect2): return region.has_point(point)),
		"The hovered field badge must not cut a hole in the first-person splash")
	assert_false(regions.any(func(region: Rect2): return region.has_point(Vector2(960, board.end.y + 2))))
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_tomato_flight_time_interpolates_linearly_in_board_space() -> void:
	var origin := Vector2(TableScenery.HAND_TRAY_RECT.end.x, MatchScreen.TOMATO_LAUNCH_Y)
	var near := Vector2(origin.x, TableScenery.SCORE_BAR_TOP)
	var far := Vector2.ZERO
	assert_eq(MatchScreen._tomato_flight_msec(origin, near), 200)
	assert_eq(MatchScreen._tomato_flight_msec(origin, far), 800)
	var half_distance := (near.distance_to(origin) + far.distance_to(origin)) * 0.5
	var middle := origin.move_toward(far, half_distance)
	assert_eq(MatchScreen._tomato_flight_msec(origin, middle), 500)


func _click(viewport: Viewport, point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	viewport.push_input(motion, true)
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = point
		click.pressed = pressed
		viewport.push_input(click, true)
