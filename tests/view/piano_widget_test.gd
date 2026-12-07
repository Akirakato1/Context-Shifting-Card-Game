extends "res://tests/test_case.gd"

const MATCH := preload("res://src/view/match/match_screen.tscn")
const PianoKeyboard := preload("res://src/view/match/piano_keyboard.gd")


func test_piano_fits_above_score_and_sends_press_and_release_without_throwing() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	table.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	table.size = Vector2(1920, 1080)
	table.render({
		"phase": GameTypes.Phase.MAIN_1, "round_number": 1, "private_player_id": "host",
		"private_hand": [], "private_abilities": [],
		"players": [{"player_id": "host", "seat_index": 0, "active": true}],
	})
	await Engine.get_main_loop().process_frame
	var toggle := table.get_node_or_null("PianoToggle") as Button
	var piano := table.get_node_or_null("PianoKeyboard") as Control
	assert_true(toggle != null and piano != null, "The dashboard needs a toggle and keyboard")
	if toggle == null or piano == null:
		table.queue_free()
		return
	var tomato := table.get_node("TomatoToggle") as Button
	var score := table.get_node("MatchScore") as Control
	var case_texture: Texture2D = piano.get("keyboard_texture")
	var white_texture: Texture2D = piano.get("white_key_texture")
	var black_texture := piano.get("black_key_texture") as AtlasTexture
	assert_eq(toggle.text, "♬")
	assert_true(toggle.get_theme_font("font").has_char(0x266c))
	assert_true(case_texture != null and case_texture.resource_path.ends_with("/piano_base.png"))
	assert_true(white_texture != null and white_texture.resource_path.ends_with("/piano_key_white.png"))
	assert_true(black_texture != null and black_texture.atlas.resource_path.ends_with("/piano_key_black.png"))
	assert_eq(toggle.position.y, tomato.position.y)
	assert_true(toggle.get_rect().end.x < tomato.position.x)
	assert_eq(toggle.z_index, tomato.z_index)
	assert_true(piano.z_index < table.get_node("PracticeCompanion").z_index)
	assert_true(piano.get_rect().end.y <= score.position.y)
	assert_true(not piano.visible)
	tomato.button_pressed = true
	var viewport := table.get_viewport()
	_mouse(viewport, toggle.get_global_rect().get_center(), true)
	_mouse(viewport, toggle.get_global_rect().get_center(), false)
	assert_true(piano.visible)

	var intents: Array = []
	table.intent_requested.connect(func(kind: StringName, payload: Dictionary):
		if kind in [&"piano_note", &"throw_tomato"]:
			intents.append([kind, payload])
	)
	var bounds := piano.get_global_rect()
	_mouse(viewport, bounds.position + bounds.size * Vector2(0.093, 0.84), true)
	assert_eq(intents, [[&"piano_note", {"note": 48, "pressed": true}]])
	_mouse(viewport, bounds.position + Vector2(100, -30), false)
	assert_eq(intents.back(), [&"piano_note", {"note": 48, "pressed": false}])

	_mouse(viewport, bounds.position + bounds.size * Vector2(0.122, 0.35), true)
	assert_eq(intents.back(), [&"piano_note", {"note": 49, "pressed": true}])
	_mouse(viewport, bounds.position + bounds.size * Vector2(0.122, 0.35), false)
	_mouse(viewport, bounds.position + bounds.size * Vector2(0.903, 0.84), true)
	assert_eq(intents.back(), [&"piano_note", {"note": 72, "pressed": true}])
	toggle.button_pressed = false
	assert_eq(intents.back(), [&"piano_note", {"note": 72, "pressed": false}])
	assert_false(piano.visible)
	_mouse(viewport, bounds.position + bounds.size * Vector2(0.903, 0.84), false)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_drag_only_plays_keys_if_the_press_started_on_a_key() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(700, 260)
	Engine.get_main_loop().root.add_child(viewport)
	var piano := PianoKeyboard.new()
	piano.position = Vector2(25, 50)
	piano.size = PianoKeyboard.PANEL_SIZE
	viewport.add_child(piano)
	await Engine.get_main_loop().process_frame
	var events: Array = []
	piano.note_changed.connect(func(note: int, pressed: bool): events.append([note, pressed]))
	var c3 := piano.position + Vector2(54, 124)
	var c_sharp3 := piano.position + Vector2(71, 53)
	var c5 := piano.position + Vector2(528, 124)
	var outside := piano.position + Vector2(100, -20)

	_mouse(viewport, piano.position + Vector2(26, 3), true)
	_drag(viewport, c3)
	_mouse(viewport, c3, false)
	_mouse(viewport, outside, true)
	_drag(viewport, c3)
	_mouse(viewport, c3, false)
	assert_true(events.is_empty())

	_mouse(viewport, c3, true)
	_drag(viewport, c_sharp3)
	_drag(viewport, c_sharp3 + Vector2(2, 1))
	_drag(viewport, outside)
	_drag(viewport, c5)
	_mouse(viewport, c5, false)
	_drag(viewport, c3)
	assert_eq(events, [[48, true], [48, false], [49, true], [49, false], [72, true], [72, false]])
	viewport.queue_free()
	await Engine.get_main_loop().process_frame


func test_remote_notes_are_played_with_the_piano_closed() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	table.render({
		"phase": GameTypes.Phase.MAIN_1, "round_number": 1, "private_player_id": "host",
		"private_hand": [], "private_abilities": [], "players": [],
	})
	var piano := table.get_node("PianoKeyboard") as Control
	var audio := table.get_node("PianoAudio")
	assert_false(piano.visible)
	table.present_piano_note({"player_id": "guest", "note": 60, "pressed": true})
	assert_eq(audio.get_child_count(), 1)
	var voice := audio.get_child(0) as AudioStreamPlayer if audio.get_child_count() == 1 else null
	assert_true(voice != null and voice.playing and voice.bus == &"Widgets")
	table.present_piano_note({"player_id": "host", "note": 48, "pressed": true})
	assert_eq(audio.get_child_count(), 1, "An echoed local note must only play once")
	table.present_piano_note({"player_id": "guest", "note": 60, "pressed": false})
	await Engine.get_main_loop().create_timer(0.24).timeout
	assert_eq(audio.get_child_count(), 1, "The remote voice is still fading after release")
	await Engine.get_main_loop().create_timer(0.13).timeout
	assert_eq(audio.get_child_count(), 0)
	table.queue_free()
	await Engine.get_main_loop().process_frame


func test_piano_highlights_are_shared_by_seat_and_release_independently() -> void:
	var table := MATCH.instantiate() as MatchScreen
	Engine.get_main_loop().root.add_child(table)
	var model := {
		"phase": GameTypes.Phase.MAIN_1, "round_number": 1, "private_player_id": "guest",
		"private_hand": [], "private_abilities": [],
		"players": [
			{"player_id": "guest", "seat_index": 1, "active": true},
			{"player_id": "host", "seat_index": 0, "active": true},
		],
	}
	table.render(model)
	var piano := table.get_node("PianoKeyboard")
	assert_true(piano.has_method("_key_colors"), "Held notes should have player highlight colors")
	if piano.has_method("_key_colors"):
		table._on_piano_key(48, true)
		table.present_piano_note({"player_id": "host", "note": 49, "pressed": true})
		var guest: Array = piano._key_colors(48)
		var host: Array = piano._key_colors(49)
		assert_eq(guest.size(), 1)
		assert_eq(host.size(), 1)
		assert_true(guest != host, "Local and remote highlights should have distinct colors")

		table.present_piano_note({"player_id": "host", "note": 48, "pressed": true})
		assert_eq(piano._key_colors(49), [])
		assert_eq(piano._key_colors(48), host + guest)
		model.players.reverse()
		table.render(model)
		assert_eq(piano._key_colors(48), host + guest)

		table.present_piano_note({"player_id": "host", "note": 48, "pressed": false})
		assert_eq(piano._key_colors(48), guest)
		table._on_piano_key(48, false)
		assert_eq(piano._key_colors(48), [])

	table.queue_free()
	await Engine.get_main_loop().process_frame


func _mouse(viewport: Viewport, point: Vector2, pressed: bool) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	viewport.push_input(motion, true)
	var click := InputEventMouseButton.new()
	click.position = point
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = pressed
	viewport.push_input(click, true)


func _drag(viewport: Viewport, point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(motion, true)
