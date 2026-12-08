extends Control

signal back_requested

const MatchScene := preload("res://src/view/match/match_screen.tscn")
const Playback := preload("res://src/view/replay/replay_playback.gd")
const Library := preload("res://src/view/replay/replay_library.gd")
const Media := preload("res://src/view/replay/replay_media.gd")
const Feedback := preload("res://src/view/common/menu_button_feedback.gd")
const ButtonArt := preload("res://src/view/match/match_button_art.gd")

var _library := Library.new()
var _playback := Playback.new()
var _media := Media.new()
var _viewport := SubViewport.new()
var _match: Control
var _title := ""
var _preferred_player := ""
var _play := false
var _delay := 0.0
var _recording := false
var _limit := -1
var _rounds := OptionButton.new()
var _play_button: Button
var _export: Button
var _back: Button
var _status := Label.new()


func _ready() -> void:
	var background := ColorRect.new()
	background.color = Color("111a21")
	background.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	for side: String in ["top", "left", "bottom", "right"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)
	margin.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	margin.add_child(body)
	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 12)
	body.add_child(controls)
	_back = _button(controls, "Match History", _back_pressed)
	_play_button = _button(controls, "Play", _toggle_play)
	_rounds.custom_minimum_size = Vector2(158, 45)
	_rounds.add_theme_font_size_override("font_size", 22)
	Feedback.skin(_rounds, ButtonArt.ACTION)
	_rounds.item_selected.connect(_seek_round)
	controls.add_child(_rounds)
	_export = _button(controls, "Export round to MP4", _export_round)
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.add_theme_font_size_override("font_size", 20)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	controls.add_child(_status)

	var aspect := AspectRatioContainer.new()
	aspect.ratio = 16.0 / 9.0
	aspect.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_child(aspect)
	var replay_frame := Control.new()
	replay_frame.mouse_filter = MOUSE_FILTER_IGNORE
	aspect.add_child(replay_frame)
	var surface := SubViewportContainer.new()
	var render_size := Vector2(Media.CAPTURE_SIZE)
	surface.size = render_size
	replay_frame.add_child(surface)
	# Fit the onscreen surface without resizing the replay's render target.
	replay_frame.resized.connect(func():
		var factor := minf(replay_frame.size.x / render_size.x, replay_frame.size.y / render_size.y)
		if factor > 0.0:
			surface.scale = Vector2.ONE * factor
			surface.position = (replay_frame.size - render_size * factor) * 0.5
	)
	_viewport.size = Media.CAPTURE_SIZE
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	surface.add_child(_viewport)
	add_child(_media)
	_media.finished.connect(_export_finished)


func render(model: Dictionary) -> void:
	var record := _library.load_match(str(model.get("replay_id", "")))
	if record.is_empty():
		_status.text = "This replay is unavailable or damaged."
		_refresh_controls()
		return
	_title = str(record.header.get("title", "Zeitklus"))
	_preferred_player = str(record.get("player_id", ""))
	if _preferred_player.is_empty():
		_preferred_player = str(record.header.get("host_player_id", ""))
	_playback.load_record(record)
	_rounds.clear()
	for round_number: int in _playback.positions.keys():
		_rounds.add_item("Round %d" % round_number, round_number)
	if _rounds.item_count > 0:
		_rounds.select(0)
	_seek_to(_playback.index)
	_status.text = "Switch viewpoint from the player list on the table."
	_refresh_controls()


func _button(parent: Control, label: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.custom_minimum_size = Vector2(140, 45)
	button.add_theme_font_size_override("font_size", 22)
	Feedback.skin(button, ButtonArt.ACTION)
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _process(delta: float) -> void:
	if not _play:
		return
	_delay -= delta
	if _delay > 0.0 or _match.replay_animation_active():
		return
	if _playback.at_end() or (_recording and _playback.index >= _limit):
		_play = false
		if _recording:
			_recording = false
			var error: Error = _media.finish_capture()
			if error == OK:
				_status.text = "Saving the MP4…"
			elif error == ERR_UNCONFIGURED:
				_status.text = Media.failure_message(error)
		_refresh_controls()
		return
	var entry := _playback.apply_next()
	_present(entry)
	_delay = _playback.next_delay()


func _present(entry: Array) -> void:
	var payload: Dictionary = entry[2]
	match String(entry[1]):
		"state":
			_match.render(_playback.model(_preferred_player))
			_match.present_ability_events(payload.get("events", []))
			var round_index := _rounds.get_item_index(int(_playback.state.get("round_number", 0)))
			if round_index >= 0:
				_rounds.select(round_index)
		"view":
			_match.update_spectator_views({str(payload.player_id): payload.layout})
		"tomato":
			_match.present_tomato_event(payload)
		"piano":
			_match.present_piano_note(payload)
		"pen":
			if _match.has_method("present_pen_layer"):
				_match.present_pen_layer(payload)


func _seek_to(step: int) -> void:
	if is_instance_valid(_match):
		_preferred_player = _match.replay_viewpoint()
		_viewport.remove_child(_match)
		_match.queue_free()
	_playback.seek(step)
	_match = MatchScene.instantiate()
	_viewport.add_child(_match)
	_match.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_match.get_node("MenuButton").hide()
	_match.render(_playback.model(_preferred_player))
	if _match.has_method("present_pen_layer"):
		for layer: Dictionary in _playback.pen_layers.values():
			_match.present_pen_layer(layer)
	_delay = _playback.next_delay()


func _seek_round(index: int) -> void:
	_play = false
	_seek_to(int(_playback.positions[_rounds.get_item_id(index)]))
	_refresh_controls()


func _toggle_play() -> void:
	if _playback.at_end():
		_rounds.select(0)
		_seek_to(0)
	_play = not _play
	_refresh_controls()


func _export_round() -> void:
	if _media.busy():
		_media.cancel()
		return
	if not Media.supported():
		_status.text = Media.unsupported_reason()
		return
	var round_number := _rounds.get_selected_id()
	if not _playback.positions.has(round_number):
		return
	_play = false
	_limit = _playback.end_of_round(round_number)
	_seek_to(int(_playback.positions[round_number]))
	_status.text = "Recording round %d from this viewpoint…" % round_number
	var error: Error = _media.start_capture(_viewport, _library, "Round %d · %s" % [round_number, _title])
	if error != OK:
		_status.text = Media.failure_message(error)
		_refresh_controls()
		return
	_recording = true
	_play = true
	_refresh_controls()


func _export_finished(error: Error, _id: String) -> void:
	_recording = false
	_play = false
	match error:
		OK: _status.text = "MP4 saved in Highlights."
		ERR_SKIP: _status.text = "Clip capture canceled."
		_: _status.text = Media.failure_message(error)
	_refresh_controls()


func _refresh_controls() -> void:
	var busy: bool = _media.busy()
	var ready := not _playback.positions.is_empty()
	_rounds.disabled = busy or not ready
	_play_button.disabled = busy or not ready
	_play_button.text = "Pause" if _play else "Play"
	_export.disabled = not ready
	_export.text = "Cancel capture" if busy else "Export round to MP4"
	_viewport.gui_disable_input = busy


func _back_pressed() -> void:
	if _media.busy():
		_media.cancel()
	back_requested.emit()
