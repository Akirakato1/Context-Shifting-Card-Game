extends Control

signal note_changed(note: int, pressed: bool)

const WHITE_NOTES := [48, 50, 52, 53, 55, 57, 59, 60, 62, 64, 65, 67, 69, 71, 72]
const PANEL_SIZE := Vector2(585, 150)
# Inner key opening in the 1689 × 434 case illustration, normalized to the control.
const KEY_BED_UV := Rect2(108.0 / 1689.0, 94.0 / 434.0, 1468.0 / 1689.0, 340.0 / 434.0)
const BLACK_WIDTH := 0.62
const BLACK_HEIGHT := 0.58
const KEY_SHADER := preload("res://src/view/match/piano_key_highlight.gdshader")
const PLAYER_COLORS := [Color("65cdff"), Color("ffc454"), Color("f58ccd"), Color("7ce9a4")]
const DEFAULT_HIGHLIGHT := Color("c9a065")

@export var keyboard_texture: Texture2D
@export var white_key_texture: Texture2D
@export var black_key_texture: Texture2D

var accepts_notes := true:
	set(value):
		accepts_notes = value
		if not value:
			release_pointer()

var _pointer_held := false
var _pointer_note := -1
var _source_notes: Dictionary[StringName, int] = {}
var _player_seats: Dictionary[StringName, int] = {}


func _ready() -> void:
	set_process_input(false)
	var highlight := ShaderMaterial.new()
	highlight.shader = KEY_SHADER
	material = highlight


func set_player_seats(players: Array) -> void:
	var seats: Dictionary[StringName, int] = {}
	for player: Dictionary in players:
		var seat := int(player.get("seat_index", -1))
		if seat >= 0 and seat < PLAYER_COLORS.size():
			seats[StringName(player.player_id)] = seat
	if seats != _player_seats:
		_player_seats = seats
		queue_redraw()


func set_source_note(source: StringName, note: int) -> int:
	var previous: int = _source_notes.get(source, -1)
	if note < 0:
		_source_notes.erase(source)
	else:
		_source_notes[source] = note
	if note != previous:
		queue_redraw()
	return previous


func clear_notes() -> void:
	_source_notes.clear()
	queue_redraw()


func release_pointer() -> void:
	if not _pointer_held:
		return
	_pointer_held = false
	set_process_input(false)
	_set_pointer_note(-1)


func _set_pointer_note(note: int) -> void:
	if note == _pointer_note:
		return
	var previous := _pointer_note
	_pointer_note = note
	if previous >= 0:
		note_changed.emit(previous, false)
	if note >= 0:
		note_changed.emit(note, true)


func _gui_input(event: InputEvent) -> void:
	if not accepts_notes or not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if event.pressed and not _pointer_held:
		var note := _note_at(event.position)
		if note >= 0:
			_pointer_held = true
			set_process_input(true)
			_set_pointer_note(note)
	accept_event()


func _input(event: InputEvent) -> void:
	if not _pointer_held:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		release_pointer()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		var local_point: Vector2 = get_global_transform_with_canvas().affine_inverse() * event.position
		_set_pointer_note(_note_at(local_point))


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()):
		release_pointer()


func _note_at(point: Vector2) -> int:
	var bed := _key_bed()
	if not bed.has_point(point):
		return -1
	for index in WHITE_NOTES.size() - 1:
		if _has_black_after(index) and _black_rect(bed, index).has_point(point):
			return WHITE_NOTES[index] + 1
	var index := mini(floori((point.x - bed.position.x) / _white_width(bed)), WHITE_NOTES.size() - 1)
	return WHITE_NOTES[index]


func _draw() -> void:
	if keyboard_texture != null:
		draw_texture_rect(keyboard_texture, Rect2(Vector2.ZERO, size), false)
	var bed := _key_bed()
	if not bed.has_area():
		return
	if white_key_texture != null:
		var width := _white_width(bed)
		for index in WHITE_NOTES.size():
			var bounds := Rect2(bed.position + Vector2(width * index, 0.0), Vector2(width, bed.size.y))
			_draw_key(white_key_texture, bounds, WHITE_NOTES[index])
	if black_key_texture != null:
		for index in WHITE_NOTES.size() - 1:
			if _has_black_after(index):
				_draw_key(black_key_texture, _black_rect(bed, index), WHITE_NOTES[index] + 1)


func _draw_key(texture: Texture2D, bounds: Rect2, note: int) -> void:
	var colors := _key_colors(note)
	if colors.size() <= 1:
		draw_texture_rect(texture, bounds, false, Color.WHITE if colors.is_empty() else colors[0])
		return
	# Give each player a strip of the original art when they hold the same key.
	var width := bounds.size.x / colors.size()
	var texture_width := texture.get_width() / float(colors.size())
	for index in colors.size():
		var destination := Rect2(bounds.position + Vector2(index * width, 0.0), Vector2(width, bounds.size.y))
		var region := Rect2(index * texture_width, 0.0, texture_width, texture.get_height())
		draw_texture_rect_region(texture, destination, region, colors[index])


func _key_colors(note: int) -> Array[Color]:
	var seats: Array[int] = []
	for source: StringName in _source_notes:
		if _source_notes[source] == note:
			seats.append(_player_seats.get(source, -1))
	seats.sort()
	var colors: Array[Color] = []
	for seat: int in seats:
		colors.append(DEFAULT_HIGHLIGHT if seat < 0 else PLAYER_COLORS[seat])
	return colors


func _key_bed() -> Rect2:
	return Rect2(KEY_BED_UV.position * size, KEY_BED_UV.size * size)


func _white_width(bed: Rect2) -> float:
	return bed.size.x / WHITE_NOTES.size()


func _black_rect(bed: Rect2, index: int) -> Rect2:
	var key_width := _white_width(bed)
	var black_width := key_width * BLACK_WIDTH
	return Rect2(bed.position + Vector2(key_width * (index + 1) - black_width * 0.5, 0.0),
		Vector2(black_width, bed.size.y * BLACK_HEIGHT))


func _has_black_after(index: int) -> bool:
	return index + 1 < WHITE_NOTES.size() and WHITE_NOTES[index + 1] - WHITE_NOTES[index] == 2
