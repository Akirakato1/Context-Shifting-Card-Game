extends Control

signal menu_requested
signal replay_requested(replay_id: String)

const Library := preload("res://src/view/replay/replay_library.gd")
const Media := preload("res://src/view/replay/replay_media.gd")
const GifShare := preload("res://src/view/replay/clip_gif_share.gd")
const ClipPopup := preload("res://src/view/replay/clip_video_popup.gd")
const CLIP_POPUP_SCENE := preload("res://src/view/replay/clip_video_popup.tscn")
const ButtonArt := preload("res://src/view/match/match_button_art.gd")
const Feedback := preload("res://src/view/common/menu_button_feedback.gd")
const ROW_SURFACE := preload("res://themes/shift_panel.tres")
const READABLE_FONT := preload("res://assets/fonts/dejavu_sans/DejaVuSans.ttf")

var library := Library.new()
var _kind := "match"
var _merge_available := false
var _merge_mode := false
var _merge_busy := false
var _ordered_clips: Array[String] = []
var _selectors: Dictionary[String, Button] = {}
var _edit_action: StringName
var _edit_id := ""
var _preview_source: WeakRef
var _gif_available := false
var _uploading_clip := ""
var _share_buttons: Dictionary[String, Button] = {}
var _upload_locked_controls: Array[Button] = []
var _unsaved_share_links: Dictionary[String, String] = {}

@onready var _media := Media.new()
@onready var _gif_share := GifShare.new()
@onready var _preview := CLIP_POPUP_SCENE.instantiate() as ClipPopup
@onready var _surface: PanelContainer = $Surface
@onready var _title: Label = $Surface/Margin/Layout/Header/Title
@onready var _favorites: CheckButton = $Surface/Margin/Layout/Header/Favorites
@onready var _merge: Button = $Surface/Margin/Layout/Header/Merge
@onready var _count: Label = $Surface/Margin/Layout/Count
@onready var _list: ScrollContainer = $Surface/Margin/Layout/List
@onready var _rows: VBoxContainer = $Surface/Margin/Layout/List/Rows
@onready var _empty: Label = $Surface/Margin/Layout/Empty
@onready var _status: Label = $Surface/Margin/Layout/Status
@onready var _back: Button = $Surface/Margin/Layout/Footer/Back
@onready var _selection: Label = $Surface/Margin/Layout/Footer/Selection
@onready var _cancel_merge: Button = $Surface/Margin/Layout/Footer/CancelMerge
@onready var _save_merge: Button = $Surface/Margin/Layout/Footer/SaveMerge
@onready var _dialog: ConfirmationDialog = $EditDialog
@onready var _dialog_title: LineEdit = $EditDialog/RecordingTitle


func _ready() -> void:
	add_child(_media)
	add_child(_gif_share)
	add_child(_preview)
	_media.finished.connect(_on_merge_finished)
	_gif_share.status_changed.connect(_on_share_progress)
	_gif_share.finished.connect(_on_share_finished)
	_preview.closed.connect(_restore_collection_focus)
	_merge_available = Media.supported()
	_gif_available = GifShare.supported()
	for control: Button in [
		_favorites, _merge, _back, _cancel_merge, _save_merge,
		_dialog.get_ok_button(), _dialog.get_cancel_button(),
	]:
		Feedback.skin(control, ButtonArt.ACTION)
	for label: Label in [_count, _empty, _status, _selection]:
		label.add_theme_font_override("font", READABLE_FONT)
	_dialog_title.add_theme_font_override("font", READABLE_FONT)
	_back.pressed.connect(func():
		if _uploading_clip.is_empty():
			menu_requested.emit()
	)
	_favorites.toggled.connect(func(_enabled: bool): _refresh())
	_merge.pressed.connect(_begin_selection)
	_cancel_merge.pressed.connect(_cancel_selection)
	_save_merge.pressed.connect(_name_merge)
	_dialog.confirmed.connect(_confirm_edit)
	_dialog.canceled.connect(func(): _edit_action = &"")
	_dialog_title.text_changed.connect(func(value: String):
		_dialog.get_ok_button().disabled = value.strip_edges().is_empty()
	)
	_dialog_title.text_submitted.connect(func(_value: String):
		if not _dialog.get_ok_button().disabled:
			_dialog.hide()
			_confirm_edit()
	)
	_refresh()


func set_page(page: StringName, _name := "", _avatar := "") -> void:
	_kind = "clip" if page == &"highlights" else "match"
	if is_node_ready():
		_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if (
		_merge_busy or not _uploading_clip.is_empty() or _preview.visible or _dialog.visible
		or not event.is_action_pressed(&"ui_cancel")
	):
		return
	get_viewport().set_input_as_handled()
	if _merge_mode:
		_cancel_selection()
	else:
		menu_requested.emit()


func _refresh() -> void:
	var clips := _kind == "clip"
	var all := library.entries(_kind)
	var filtering := _favorites.button_pressed and not _merge_mode
	var shown := all.filter(func(row: Dictionary) -> bool: return not filtering or bool(row.get("favorite", false)))
	var focus := get_viewport().gui_get_focus_owner()
	var row_focus := _rows.get_path_to(focus) if focus != null and _rows.is_ancestor_of(focus) else NodePath()
	_title.text = "Highlights" if clips else "Match History"
	_merge.visible = clips and not _merge_mode
	_merge.disabled = all.size() < 2 or not _merge_available
	_merge.tooltip_text = Media.unsupported_reason() if not _merge_available else "Select at least two clips to merge."
	_merge.accessibility_description = _merge.tooltip_text
	_favorites.visible = not _merge_mode
	_back.disabled = _merge_busy
	_cancel_merge.visible = _merge_mode
	_save_merge.visible = _merge_mode
	_count.text = "%d of %d saved" % [shown.size(), all.size()] if filtering else "%d saved" % all.size()
	_list.visible = not shown.is_empty()
	_empty.visible = not _list.visible
	if filtering:
		_empty.text = "No favorites yet."
	elif clips:
		_empty.text = "No highlights yet. Open a replay in Match History to save a round as a clip."
	else:
		_empty.text = "Finish a match to save your first replay."
	_selectors.clear()
	_share_buttons.clear()
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	for row: Dictionary in shown:
		_add_row(row)
	_update_selection()
	if not row_focus.is_empty():
		var next_focus := _rows.get_node_or_null(row_focus) as Control
		if next_focus == null:
			next_focus = _favorites
		next_focus.grab_focus.call_deferred()


func _add_row(row: Dictionary) -> void:
	var id := str(row.id)
	var favorite := bool(row.get("favorite", false))
	var title := _recording_title(row)
	var panel := PanelContainer.new()
	panel.name = id
	panel.add_theme_stylebox_override("panel", ROW_SURFACE)
	_rows.add_child(panel)
	var margin := MarginContainer.new()
	margin.name = "Margin"
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var line := HBoxContainer.new()
	line.name = "Actions"
	line.add_theme_constant_override("separation", 12)
	margin.add_child(line)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(info)
	var name_label := _row_label(title, 25)
	var details := _row_label(_recording_details(row), 17)
	details.add_theme_color_override("font_color", Color("adbac9"))
	info.add_child(name_label)
	info.add_child(details)
	if _merge_mode:
		var choose := _row_button(line, "Select", 150)
		choose.name = "Select"
		choose.accessibility_name = "Select %s for the merge" % title
		choose.toggle_mode = true
		choose.toggled.connect(_select_clip.bind(id))
		_selectors[id] = choose
		return
	if _kind == "clip":
		_add_clip_open_buttons(line, id, title)
		var share := _row_button(line, "Upload GIF", 142)
		share.name = "ShareGif"
		share.pressed.connect(_offer_gif_share.bind(id, title))
		_share_buttons[id] = share
		_update_share_button(id)
	else:
		var replay := _row_button(line, "Replay", 122)
		replay.pressed.connect(func(): replay_requested.emit(id))
	var star := _row_button(line, "Unfavorite" if favorite else "Favorite", 134)
	star.name = "Favorite"
	star.toggle_mode = true
	star.set_pressed_no_signal(favorite)
	star.toggled.connect(func(enabled: bool): _set_favorite(id, enabled))
	if _kind == "clip":
		var rename := _row_button(line, "Rename", 112)
		rename.pressed.connect(_show_edit.bind(&"rename", id, title))
	var remove := _row_button(line, "Delete", 104)
	remove.pressed.connect(_show_edit.bind(&"delete", id, title))


func _recording_title(row: Dictionary) -> String:
	var title := str(row.get("title", "")).strip_edges()
	return title if not title.is_empty() else ("Untitled clip" if _kind == "clip" else "Saved match")


func _recording_details(row: Dictionary) -> String:
	var details := PackedStringArray()
	if _kind == "match":
		details.append("Practice" if bool(row.get("practice", false)) else "Online")
		var rounds := int(row.get("rounds", 0))
		if rounds > 0:
			details.append("%d %s" % [rounds, "round" if rounds == 1 else "rounds"])
		var winner := str(row.get("winner", ""))
		if not winner.is_empty():
			details.append("%s won" % winner)
	var created := int(row.get("created", 0))
	if created > 0:
		var local := created + int(Time.get_time_zone_from_system().bias) * 60
		details.append(Time.get_datetime_string_from_unix_time(local, true).left(16))
	return "  ·  ".join(details)


func _row_label(value: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = value
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.add_theme_font_override("font", READABLE_FONT)
	label.add_theme_font_size_override("font_size", font_size)
	return label


func _row_button(line: Control, caption: String, width: float) -> Button:
	var button := Button.new()
	button.name = caption.to_pascal_case()
	button.text = caption
	button.accessibility_name = caption
	button.custom_minimum_size = Vector2(width, 42)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 21)
	line.add_child(button)
	Feedback.skin(button, ButtonArt.ACTION)
	return button


func _add_clip_open_buttons(line: HBoxContainer, id: String, title: String) -> void:
	var web := OS.has_feature("web")
	var folder := _clip_icon_button(line, "RevealClip", &"download" if web else &"folder",
		"Download clip" if web else "Show in folder")
	folder.pressed.connect(_reveal_clip.bind(id))
	var play := _clip_icon_button(line, "PlayClip", &"play", "Play clip")
	play.pressed.connect(_preview_clip.bind(id, title, play))


func _clip_icon_button(line: HBoxContainer, button_name: String, icon_name: StringName, label: String) -> Button:
	var button := _row_button(line, button_name, 50)
	button.name = button_name
	button.text = ""
	button.icon = ClipPopup.icon(icon_name)
	button.expand_icon = true
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_theme_constant_override("icon_max_width", 24)
	button.accessibility_name = label
	return button


func _reveal_clip(id: String) -> void:
	if OS.has_feature("web"):
		var result := Media.open_clip(library, id)
		if result != OK:
			_notice("Could not download the clip. %s" % error_string(result), true)
		return
	var path := library.clip_path(id)
	if path.is_empty() or not FileAccess.file_exists(path):
		_notice("This clip is missing.", true)
		return
	var absolute := ProjectSettings.globalize_path(path)
	var result := OS.shell_show_in_file_manager(absolute, false)
	if result != OK:
		result = OS.shell_open(absolute.get_base_dir())
	if result != OK:
		_notice("Could not open the clip folder. %s" % error_string(result), true)


func _preview_clip(id: String, title: String, source: Button) -> void:
	_preview_source = weakref(source)
	_surface.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	_preview.show_clip(library.clip_path(id), title)


func _restore_collection_focus() -> void:
	_surface.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
	if _preview_source == null:
		return
	var source := _preview_source.get_ref() as Button
	_preview_source = null
	if is_instance_valid(source) and source.is_visible_in_tree():
		source.grab_focus()


func _share_url(id: String) -> String:
	return _unsaved_share_links.get(id, str(library.metadata("clip", id).get("share_url", "")))


func _update_share_button(id: String) -> void:
	var button: Button = _share_buttons.get(id)
	if not is_instance_valid(button):
		return
	var has_link := not _share_url(id).is_empty()
	button.text = "Copy Link" if has_link else "Upload GIF"
	button.accessibility_name = button.text
	button.disabled = not has_link and not _gif_available
	button.accessibility_description = (
		"GIF upload requires the desktop build and FFmpeg." if button.disabled else ""
	)


func _offer_gif_share(id: String, title: String) -> void:
	if not _uploading_clip.is_empty() or _gif_share.busy():
		return
	var url := _share_url(id)
	if not url.is_empty():
		_copy_share_link(url)
	elif _gif_available:
		_show_edit(&"upload_gif", id, title)


func _copy_share_link(url: String) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(url)
		_notice("GIF link copied.")
		return
	_dialog.title = "GIF Link"
	_dialog.dialog_text = "Select and copy this link."
	_dialog.ok_button_text = "Close"
	_dialog_title.visible = true
	_dialog_title.editable = false
	_dialog_title.text = url
	_dialog.get_ok_button().disabled = false
	_dialog.popup_centered(Vector2i(590, 136))
	_dialog_title.grab_focus()
	_dialog_title.select_all()


func _start_gif_share(id: String) -> void:
	if not _gif_available or not _uploading_clip.is_empty() or _gif_share.busy() or not _share_url(id).is_empty():
		return
	_uploading_clip = id
	var controls := _rows.find_children("*", "Button", true, false)
	controls.append_array([_back, _merge, _favorites])
	for button: Button in controls:
		if not button.disabled:
			button.disabled = true
			_upload_locked_controls.append(button)
	var share: Button = _share_buttons.get(id)
	if is_instance_valid(share):
		share.text = "Uploading…"
		share.accessibility_name = share.text
	_notice("Preparing GIF…")
	var result := _gif_share.start(library, id)
	if result != OK:
		_on_share_finished(id, "", "Could not start GIF upload. %s" % error_string(result))


func _on_share_progress(message: String) -> void:
	if not _uploading_clip.is_empty() and not message.is_empty():
		_notice(message)


func _on_share_finished(id: String, url: String, error_message: String) -> void:
	if _uploading_clip.is_empty() or _uploading_clip != id:
		return
	_uploading_clip = ""
	for button: Button in _upload_locked_controls:
		if is_instance_valid(button):
			button.disabled = false
	_upload_locked_controls.clear()
	var stored := str(library.metadata("clip", id).get("share_url", ""))
	if url.is_empty():
		_notice(error_message if not error_message.is_empty() else "Could not upload the GIF.", true)
	elif url != stored:
		_unsaved_share_links[id] = url
		_notice("GIF uploaded, but its link could not be saved. Use Copy Link before leaving.", true)
	elif not error_message.is_empty():
		_notice(error_message, true)
	else:
		_notice("GIF uploaded. Use Copy Link to share it.")
	_update_share_button(id)
	var share: Button = _share_buttons.get(id)
	if is_instance_valid(share) and not _preview.visible:
		share.grab_focus()


func _set_favorite(id: String, enabled: bool) -> void:
	var result := library.favorite(_kind, id, enabled)
	_notice("" if result == OK else "Couldn't update favorites. %s" % error_string(result), result != OK)
	_refresh()


func _begin_selection() -> void:
	if _merge.disabled:
		return
	_merge_mode = true
	_ordered_clips.clear()
	_notice("")
	_refresh()


func _cancel_selection() -> void:
	_merge_mode = false
	_ordered_clips.clear()
	_notice("")
	_refresh()


func _select_clip(enabled: bool, id: String) -> void:
	if _merge_busy:
		return
	if enabled and not _ordered_clips.has(id):
		_ordered_clips.append(id)
	elif not enabled:
		_ordered_clips.erase(id)
	_update_selection()


func _update_selection() -> void:
	for id: String in _selectors:
		var button := _selectors[id]
		var index := _ordered_clips.find(id)
		button.text = "%d · Selected" % (index + 1) if index >= 0 else "Select"
		button.set_pressed_no_signal(index >= 0)
		button.disabled = _merge_busy
	_selection.text = "%d selected · Select in playback order" % _ordered_clips.size() if _merge_mode else ""
	_cancel_merge.disabled = _merge_busy
	_save_merge.disabled = _merge_busy or _ordered_clips.size() < 2


func _name_merge() -> void:
	if not _save_merge.disabled:
		_show_edit(&"merge", "", "Merged Highlights")


func _show_edit(action: StringName, id: String, title: String) -> void:
	if not _uploading_clip.is_empty():
		return
	_edit_action = action
	_edit_id = id
	_dialog_title.visible = action in [&"rename", &"merge"]
	_dialog_title.editable = true
	_dialog_title.text = title if _dialog_title.visible else ""
	match action:
		&"delete":
			_dialog.title = "Delete Clip" if _kind == "clip" else "Delete Replay"
			_dialog.dialog_text = "Delete “%s” from this device?" % title
			_dialog.ok_button_text = "Delete"
		&"rename":
			_dialog.title = "Rename Clip"
			_dialog.dialog_text = ""
			_dialog.ok_button_text = "Save"
		&"merge":
			_dialog.title = "Name Merged Clip"
			_dialog.dialog_text = ""
			_dialog.ok_button_text = "Merge"
		&"upload_gif":
			_dialog.title = "Upload GIF to Catbox"
			_dialog.dialog_text = "Upload a GIF of “%s” to Catbox anonymously? Anyone with the link can view this GIF." % title
			_dialog.ok_button_text = "Upload GIF"
	_dialog.get_ok_button().disabled = _dialog_title.visible and _dialog_title.text.strip_edges().is_empty()
	_dialog.popup_centered(Vector2i(590, 136))
	if _dialog_title.visible:
		_dialog_title.grab_focus()
		_dialog_title.select_all()
	else:
		_dialog.get_cancel_button().grab_focus()


func _confirm_edit() -> void:
	var action := _edit_action
	_edit_action = &""
	var result: Error
	match action:
		&"delete": result = library.remove(_kind, _edit_id)
		&"rename": result = library.rename_clip(_edit_id, _dialog_title.text)
		&"merge":
			_start_merge()
			return
		&"upload_gif":
			_start_gif_share(_edit_id)
			return
		_: return
	_notice("" if result == OK else "Couldn't update the library. %s" % error_string(result), result != OK)
	_refresh()


func _start_merge() -> void:
	_merge_busy = true
	_back.disabled = true
	_notice("Merging clips…")
	_update_selection()
	var result := _media.merge(library, _ordered_clips.duplicate(), _dialog_title.text.strip_edges())
	if result != OK and _merge_busy:
		_on_merge_finished(result, "")


func _on_merge_finished(result: Error, _clip_id: String) -> void:
	_merge_busy = false
	if result == OK:
		_merge_mode = false
		_ordered_clips.clear()
		_favorites.set_pressed_no_signal(false)
		_notice("Merged clip saved.")
	else:
		_notice("Couldn't merge clips. %s" % error_string(result), true)
	_refresh()


func _notice(message: String, failed := false) -> void:
	_status.text = message
	_status.visible = not message.is_empty()
	_status.add_theme_color_override("font_color", Color("ffaaa5") if failed else Color("a7d8c4"))
