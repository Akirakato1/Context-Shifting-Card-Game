extends Control

signal layer_requested(payload: Dictionary)
signal mode_selected_changed(selected: bool)

const Ink := preload("res://src/core/match/table_ink.gd")
const ButtonArt := preload("res://src/view/match/match_button_art.gd")
const NEAR_MARGIN := 0.08
const FAR_MARGIN := 0.21

var controls := HBoxContainer.new()
var _pen := Button.new()
var _eraser := Button.new()
var _clear := Button.new()
var _player_id: StringName
var _seat_index := 0
var _board := Rect2()
var _ink_scale := 1.0
var _layers: Dictionary[StringName, PackedVector2Array] = {}
var _seats: Dictionary[StringName, int] = {}
var _held := false
var _last_point := Vector2.INF
var _next_update_msec := 0
var _dirty := false


func _init() -> void:
	name = "BoardPen"
	mouse_filter = MOUSE_FILTER_IGNORE
	controls.name = "PenControls"
	controls.mouse_filter = MOUSE_FILTER_IGNORE
	controls.add_theme_constant_override("separation", 6)
	controls.hide()
	var group := ButtonGroup.new()
	group.allow_unpress = true
	for button: Button in [_pen, _eraser, _clear]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 18)
		ButtonArt.skin(button, ButtonArt.PILL)
		controls.add_child(button)
	_pen.name = "Pen"
	_pen.text = "Pen"
	_pen.accessibility_name = "Toggle board pen"
	_pen.toggle_mode = true
	_pen.button_group = group
	_eraser.name = "Eraser"
	_eraser.text = "Erase"
	_eraser.accessibility_name = "Erase your drawing"
	_eraser.toggle_mode = true
	_eraser.button_group = group
	_clear.name = "Clear"
	_clear.text = "Clear"
	_clear.accessibility_name = "Clear your drawing"
	_clear.pressed.connect(clear_own_layer)
	_pen.toggled.connect(func(enabled: bool): mode_selected_changed.emit(enabled))
	_eraser.toggled.connect(func(enabled: bool): mode_selected_changed.emit(enabled))


func set_board(rect: Rect2, ui_scale: float) -> void:
	if _board == rect and _ink_scale == ui_scale:
		return
	_board = rect
	_ink_scale = ui_scale
	queue_redraw()


func configure(player_id: StringName, seat: int, shown: bool, blocked: bool) -> void:
	_player_id = player_id
	_seat_index = clampi(seat, 0, GameTypes.PLAYER_WIDGET_COLORS.size() - 1)
	var disabled := not shown or blocked
	if controls.visible == shown and _pen.disabled == disabled:
		return
	controls.visible = shown
	for button: Button in [_pen, _eraser, _clear]:
		button.disabled = disabled
	if disabled:
		end_stroke()
		if not shown:
			disable_mode()


func disable_mode() -> void:
	_pen.set_pressed_no_signal(false)
	_eraser.set_pressed_no_signal(false)
	end_stroke()


func mode_selected() -> bool:
	return controls.visible and not _pen.disabled and (_pen.button_pressed or _eraser.button_pressed)


func drawing() -> bool:
	return _held


func contains(point: Vector2) -> bool:
	if not _board.has_point(point):
		return false
	var uv := _encode_point(point)
	return uv.x >= 0.0 and uv.x <= 1.0


func begin_stroke(point: Vector2) -> void:
	if not mode_selected() or not contains(point):
		return
	_held = true
	_last_point = Vector2.INF
	continue_stroke(point)


func continue_stroke(point: Vector2) -> void:
	if not _held:
		return
	if not contains(point):
		_last_point = Vector2.INF
		return
	var previous := _last_point if _last_point.is_finite() else point
	if _last_point.is_finite() and previous.distance_squared_to(point) < pow(2.0 * _ink_scale, 2.0):
		return
	_last_point = point
	var points: PackedVector2Array = _layers.get(_player_id, PackedVector2Array())
	if _eraser.button_pressed:
		var kept := _erase(points, previous, point)
		if kept == points:
			return
		points = kept
	else:
		var current_ink := _encode_point(point)
		var previous_ink := _encode_point(previous)
		# Collapse the initial dot into the first line as soon as the pointer moves.
		if points.size() >= 2 and points[-2] == previous_ink and points[-1] == previous_ink:
			points[-1] = current_ink
		else:
			points.append(previous_ink)
			points.append(current_ink)
	_replace_own_layer(points)


func end_stroke() -> void:
	if _held and _dirty and not _pen.disabled:
		_send_layer(Time.get_ticks_msec())
	_held = false
	_last_point = Vector2.INF


func clear_own_layer() -> void:
	if not _clear.disabled and _layers.has(_player_id):
		_replace_own_layer(PackedVector2Array())
		_send_layer(Time.get_ticks_msec())


func replace_layer(payload: Dictionary) -> void:
	var id := StringName(payload.get("player_id", ""))
	var encoded: Variant = payload.get("ink")
	var seat: Variant = payload.get("seat_index")
	if id.is_empty() or not encoded is String or not seat is int or seat < 0 or seat >= GameTypes.PLAYER_WIDGET_COLORS.size():
		return
	if encoded.is_empty():
		_layers.erase(id)
		_seats.erase(id)
	else:
		var points := Ink.decode(encoded)
		if points.is_empty():
			return
		_layers[id] = points
		_seats[id] = seat
	queue_redraw()


func clear_layers() -> void:
	_layers.clear()
	_seats.clear()
	_dirty = false
	end_stroke()
	queue_redraw()


func _process(_delta: float) -> void:
	if not _dirty or _pen.disabled or _player_id.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now < _next_update_msec:
		return
	_send_layer(now)


func _send_layer(now: int) -> void:
	_next_update_msec = now + Ink.UPDATE_INTERVAL_MSEC
	_dirty = false
	layer_requested.emit({"ink": Ink.encode(_layers.get(_player_id, PackedVector2Array()))})


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		end_stroke()


func _replace_own_layer(points: PackedVector2Array) -> void:
	if points.is_empty():
		_layers.erase(_player_id)
		_seats.erase(_player_id)
	else:
		_layers[_player_id] = points.slice(maxi(0, points.size() - Ink.MAX_SEGMENTS * 2))
		_seats[_player_id] = _seat_index
	_dirty = true
	queue_redraw()


func _erase(points: PackedVector2Array, previous: Vector2, current: Vector2) -> PackedVector2Array:
	var result := PackedVector2Array()
	for index in range(0, points.size(), 2):
		var first := _draw_point(points[index])
		var last := _draw_point(points[index + 1])
		var retained := Ink.erase_segment(first, last, previous, current, _ink_scale)
		if retained.size() == 2 and retained[0] == first and retained[1] == last:
			result.append(points[index])
			result.append(points[index + 1])
		else:
			for point in retained:
				result.append(_encode_point(point))
	return result


func _encode_point(point: Vector2) -> Vector2:
	var uv := (point - _board.position) / _board.size
	var margin := lerpf(FAR_MARGIN, NEAR_MARGIN, uv.y)
	return Vector2(inverse_lerp(margin, 1.0 - margin, uv.x), uv.y)


func _draw_point(uv: Vector2) -> Vector2:
	var margin := lerpf(FAR_MARGIN, NEAR_MARGIN, uv.y)
	return _board.position + _board.size * Vector2(lerpf(margin, 1.0 - margin, uv.x), uv.y)


func _draw() -> void:
	if not _board.has_area():
		return
	var width := Ink.PEN_WIDTH * _ink_scale
	for player_id: StringName in _layers:
		var color: Color = GameTypes.PLAYER_WIDGET_COLORS[_seats[player_id]]
		var points := PackedVector2Array()
		for uv in _layers[player_id]:
			points.append(_draw_point(uv))
		draw_multiline(points, color, width, true)
		for point in points:
			draw_circle(point, width * 0.5, color, true, -1.0, true)
