extends "res://tests/test_case.gd"

const Match := preload("res://src/view/match/match_screen.tscn")
const Ink := preload("res://src/core/match/table_ink.gd")
const Piano := preload("res://src/view/match/piano_keyboard.gd")


func test_pen_uses_piano_colors_and_erases_only_a_piece_of_the_local_line() -> void:
	assert_eq(Piano.PLAYER_COLORS, GameTypes.PLAYER_WIDGET_COLORS)
	assert_eq(Ink.ERASER_WIDTH, Ink.PEN_WIDTH * 1.5)
	var table := Match.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	table.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1920, 1080)
	table.render({
		"phase": GameTypes.Phase.MAIN_1, "round_number": 1, "private_player_id": "one",
		"players": [
			{"player_id": "one", "seat_index": 0, "active": true},
			{"player_id": "two", "seat_index": 1, "active": true},
		],
	})
	await Engine.get_main_loop().process_frame
	var controls: HBoxContainer = table.get_node("PenControls")
	assert_true(controls.visible)
	assert_true(controls.position.y >= table.get_node("SortControls/Rank").get_global_rect().end.y)
	assert_true(controls.position.y + controls.size.y <= 1080.0)
	var pen: Control = table.get_node("BoardPen")
	var remote := Ink.encode(PackedVector2Array([Vector2(0.4, 0.5), Vector2(0.6, 0.5)]))
	table.present_pen_layer({"ink": remote, "player_id": "two", "seat_index": 1})
	var original: PackedVector2Array = pen._layers[&"two"].duplicate()
	controls.get_node("Pen").button_pressed = true
	pen.begin_stroke(Vector2(750, 540))
	pen.continue_stroke(Vector2(1170, 540))
	pen.end_stroke()
	assert_eq(pen._layers[&"one"].size(), 2)
	controls.get_node("Eraser").button_pressed = true
	pen.begin_stroke(Vector2(960, 510))
	pen.continue_stroke(Vector2(960, 570))
	pen.end_stroke()
	var remainder: PackedVector2Array = pen._layers[&"one"]
	assert_eq(remainder.size(), 4, "Erasing the middle retains both ends.")
	if remainder.size() == 4:
		var left: Vector2 = pen._draw_point(remainder[1])
		var right: Vector2 = pen._draw_point(remainder[2])
		assert_true(absf(right.x - left.x - Ink.ERASER_WIDTH - Ink.PEN_WIDTH) < 1.0)
	assert_eq(pen._layers[&"two"], original)
	controls.get_node("Clear").pressed.emit()
	assert_false(pen._layers.has(&"one"))
	assert_eq(pen._layers[&"two"], original)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_board_pointer_routes_to_pen_and_modal_blocks_strokes() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	Engine.get_main_loop().root.add_child(viewport)
	var table := Match.instantiate() as MatchScreen
	viewport.add_child(table)
	table.render({
		"phase": GameTypes.Phase.MAIN_1, "round_number": 1, "private_player_id": "one",
		"players": [{"player_id": "one", "seat_index": 0, "active": true}],
	})
	await Engine.get_main_loop().process_frame
	var pen: Control = table.get_node("BoardPen")
	var controls: HBoxContainer = table.get_node("PenControls")
	var tomato: Button = table.get_node("TomatoToggle")
	tomato.button_pressed = true
	controls.get_node("Pen").button_pressed = true
	assert_false(tomato.button_pressed, "Pen mode and tomato mode cannot both capture a board press.")
	var updates := []
	table.intent_requested.connect(func(kind: StringName, payload: Dictionary):
		if kind == &"pen_layer":
			updates.append(payload)
	)
	_click(viewport, Vector2(720, 550), true)
	assert_true(pen.drawing())
	_click(viewport, Vector2(720, 550), false)
	assert_false(pen.drawing())
	assert_eq(updates.size(), 1)
	table._set_match_menu_open(true)
	_click(viewport, Vector2(720, 550), true)
	_click(viewport, Vector2(720, 550), false)
	assert_eq(updates.size(), 1)
	viewport.queue_free()
	await Engine.get_main_loop().process_frame


func _click(viewport: Viewport, point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	viewport.push_input(event, true)
