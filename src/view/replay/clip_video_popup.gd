extends Control

signal closed

const Backend := preload("res://src/view/replay/clip_video_backend.gd")
const ButtonArt := preload("res://src/view/match/match_button_art.gd")
const Feedback := preload("res://src/view/common/menu_button_feedback.gd")
const Preferences := preload("res://src/view/app/gameplay_preferences.gd")
const SEEK_STEP := 5.0
const ICON_MARKUP := {
	&"folder": '<path d="M3 6.5h6l2 2.5h10v10H3z" fill="none" stroke="#f3e6c5" stroke-width="1.7" stroke-linejoin="round"/>',
	&"play": '<path d="M7 4.5v15l12-7.5z" fill="#f3e6c5" stroke="#f3e6c5" stroke-linejoin="round"/>',
	&"pause": '<path d="M7 5h3v14H7zm7 0h3v14h-3z" fill="#f3e6c5"/>',
	&"close": '<path d="m6 6 12 12M18 6 6 18" fill="none" stroke="#f3e6c5" stroke-width="2" stroke-linecap="round"/>',
	&"fullscreen": '<path d="M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6" fill="none" stroke="#f3e6c5" stroke-width="1.8" stroke-linecap="round"/>',
	&"popup": '<path d="M4 10h6V4m4 0v6h6m0 4h-6v6m-4 0v-6H4" fill="none" stroke="#f3e6c5" stroke-width="1.8" stroke-linecap="round"/>',
	&"download": '<path d="M12 4v11m-4-4 4 4 4-4M5 16v4h14v-4" fill="none" stroke="#f3e6c5" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>',
}

static var _icons: Dictionary[StringName, Texture2D] = {}

var _fullscreen := false
var _desktop_window: Window
var _previous_mode: Window.Mode
var _previous_geometry: Rect2i
var _music_bus := -1
var _music_was_muted := false

@onready var _backend := Backend.new()
@onready var _card: PanelContainer = $Card
@onready var _title: Label = $Card/Margin/Layout/Header/Title
@onready var _close: Button = $Card/Margin/Layout/Header/Close
@onready var _aspect: AspectRatioContainer = $Card/Margin/Layout/Stage/Video
@onready var _status: Label = $Card/Margin/Layout/Stage/Status
@onready var _backward: Button = $Card/Margin/Layout/Controls/Backward
@onready var _playback: Button = $Card/Margin/Layout/Controls/Playback
@onready var _forward: Button = $Card/Margin/Layout/Controls/Forward
@onready var _time: Label = $Card/Margin/Layout/Controls/Time
@onready var _volume: HSlider = $Card/Margin/Layout/Controls/Volume
@onready var _expand: Button = $Card/Margin/Layout/Controls/Fullscreen


func _ready() -> void:
	_backend.name = "Player"
	_backend.expand = true
	_backend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_aspect.add_child(_backend)
	_backend.status_changed.connect(_show_status)
	_backend.playback_changed.connect(_show_playback)
	for button: Button in [_close, _backward, _playback, _forward, _expand]:
		Feedback.skin(button, ButtonArt.ACTION)
	_close.icon = icon(&"close")
	_close.pressed.connect(close)
	_backward.pressed.connect(func(): _backend.seek_relative(-SEEK_STEP))
	_playback.pressed.connect(_backend.toggle_playback)
	_forward.pressed.connect(func(): _backend.seek_relative(SEEK_STEP))
	_volume.value_changed.connect(_apply_volume)
	_expand.pressed.connect(func(): _set_fullscreen(not _fullscreen))
	var parent := get_parent() as Control
	if parent != null:
		parent.item_rect_changed.connect(_fit_viewport)
	get_viewport().size_changed.connect(_fit_viewport)
	_fit_viewport()
	_apply_volume(_volume.value)
	_show_playback(false)
	_set_fullscreen(false)
	set_process(false)


static func icon(id: StringName) -> Texture2D:
	if not _icons.has(id):
		var image := Image.new()
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">%s</svg>'
		if image.load_svg_from_string(svg % ICON_MARKUP[id], 2.0) == OK:
			_icons[id] = ImageTexture.create_from_image(image)
	return _icons.get(id)


func show_clip(path: String, title: String) -> void:
	_title.text = title
	show()
	_mute_background_music()
	_close.grab_focus()
	_show_playback(false)
	_show_status("Loading clip…")
	var result := _backend.open_clip(path)
	if result != OK and (_status.text.is_empty() or _status.text == "Loading clip…"):
		_show_status("Could not open the clip. %s" % error_string(result))


func close() -> void:
	hide()
	_set_fullscreen(false)
	_backend.stop_clip()
	_restore_background_music()
	set_process(false)
	closed.emit()


func _input(event: InputEvent) -> void:
	if not visible or _playback.disabled or _volume.has_focus() or not event is InputEventKey:
		return
	if not event.pressed or event.echo or event.keycode not in [KEY_LEFT, KEY_RIGHT]:
		return
	get_viewport().set_input_as_handled()
	_backend.seek_relative(-SEEK_STEP if event.keycode == KEY_LEFT else SEEK_STEP)


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed(&"ui_cancel"):
		return
	get_viewport().set_input_as_handled()
	if _fullscreen:
		_set_fullscreen(false)
	else:
		close()


func _process(_delta: float) -> void:
	var position := _format_time(_backend.position_seconds())
	var duration := _backend.duration_seconds()
	var display := "%s / %s" % [position, _format_time(duration)] if duration > 0.0 else position
	if _time.text != display:
		_time.text = display


func _exit_tree() -> void:
	_restore_desktop_window()
	_restore_background_music()


func _fit_viewport() -> void:
	var parent := get_parent() as Control
	var bounds := get_viewport_rect()
	if parent != null:
		bounds = parent.get_global_transform().affine_inverse() * bounds
	position = bounds.position
	size = bounds.size


func _show_status(message: String) -> void:
	var loading := not message.is_empty()
	_status.text = message
	_status.visible = loading
	_backward.disabled = loading
	_playback.disabled = loading
	_forward.disabled = loading
	_time.visible = not loading
	set_process(visible and not loading)


func _show_playback(playing: bool) -> void:
	_playback.icon = icon(&"pause" if playing else &"play")
	_playback.accessibility_name = "Pause" if playing else "Play"


func _apply_volume(percent: float) -> void:
	_backend.volume_db = linear_to_db(percent / 100.0) if percent > 0.0 else -80.0


func _mute_background_music() -> void:
	if _music_bus >= 0:
		return
	_music_bus = AudioServer.get_bus_index(Preferences.MUSIC)
	if _music_bus >= 0:
		_music_was_muted = AudioServer.is_bus_mute(_music_bus)
		AudioServer.set_bus_mute(_music_bus, true)


func _restore_background_music() -> void:
	if _music_bus >= 0:
		AudioServer.set_bus_mute(_music_bus, _music_was_muted)
		_music_bus = -1


func _set_fullscreen(enabled: bool) -> void:
	_fullscreen = enabled
	if enabled:
		_enter_desktop_fullscreen()
	else:
		_restore_desktop_window()
	_card.anchor_left = 0.0 if enabled else 0.13
	_card.anchor_top = 0.0 if enabled else 0.09
	_card.anchor_right = 1.0 if enabled else 0.87
	_card.anchor_bottom = 1.0 if enabled else 0.91
	_card.offset_left = 0.0
	_card.offset_top = 0.0
	_card.offset_right = 0.0
	_card.offset_bottom = 0.0
	_expand.icon = icon(&"popup" if enabled else &"fullscreen")
	_expand.accessibility_name = "Return to popup size" if enabled else "Fullscreen"


func _enter_desktop_fullscreen() -> void:
	if OS.has_feature("web") or DisplayServer.get_name() == "headless":
		return
	var window := get_tree().root
	if window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]:
		return
	_desktop_window = window
	_previous_mode = window.mode
	_previous_geometry = Rect2i(window.position, window.size)
	window.mode = Window.MODE_FULLSCREEN


func _restore_desktop_window() -> void:
	if not is_instance_valid(_desktop_window):
		return
	var window := _desktop_window
	_desktop_window = null
	window.mode = _previous_mode
	if _previous_mode == Window.MODE_WINDOWED:
		window.size = _previous_geometry.size
		window.position = _previous_geometry.position


func _format_time(seconds: float) -> String:
	var whole := maxi(0, floori(seconds))
	return "%d:%02d" % [floori(whole / 60.0), whole % 60]
