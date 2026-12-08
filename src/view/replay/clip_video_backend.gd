extends VideoStreamPlayer

signal status_changed(message: String)
signal playback_changed(playing: bool)

const ReplayMedia := preload("res://src/view/replay/replay_media.gd")
const MAX_PREVIEW_BYTES := 512 * 1024 * 1024

var _preview_path := ""
var _process_id := -1
var _at_end := false


func _ready() -> void:
	set_process(false)
	finished.connect(_on_finished)


func open_clip(file_path: String) -> Error:
	stop_clip()
	if file_path.is_empty() or not FileAccess.file_exists(file_path):
		status_changed.emit("This clip is missing.")
		return ERR_FILE_NOT_FOUND
	var encoder := ReplayMedia._find_encoder()
	if encoder.is_empty():
		var message := "Download this clip to watch it." if OS.has_feature("web") else "Install FFmpeg with Theora and Vorbis support to preview clips in the game."
		status_changed.emit(message)
		return ERR_UNAVAILABLE
	var temporary := FileAccess.create_temp(FileAccess.WRITE, "zeitklus-preview-", "ogv", true)
	if temporary == null:
		var error := FileAccess.get_open_error()
		status_changed.emit("Could not create a temporary preview file.")
		return error
	_preview_path = temporary.get_path_absolute()
	temporary.close()
	_process_id = OS.create_process(encoder, _preview_arguments(file_path, _preview_path))
	if _process_id < 0:
		_clear_preview()
		status_changed.emit("Could not start FFmpeg to preview this clip.")
		return ERR_CANT_FORK
	set_process(true)
	status_changed.emit("Preparing clip preview…")
	return OK


func stop_clip() -> void:
	_clear_preview()
	playback_changed.emit(false)
	status_changed.emit("")


func toggle_playback() -> void:
	if stream == null:
		return
	if is_playing():
		paused = not paused
	else:
		_at_end = false
		paused = false
		play()
	playback_changed.emit(is_preview_playing())


func seek_relative(seconds: float) -> void:
	var length := duration_seconds()
	if length <= 0.0:
		return
	# Theora accepts positions strictly before the end of the stream.
	var target := clampf(position_seconds() + seconds, 0.0, maxf(0.0, length - 0.001))
	if not is_playing():
		paused = true
		play()
	_at_end = false
	stream_position = target


func is_preview_playing() -> bool:
	return is_playing() and not paused


func position_seconds() -> float:
	return duration_seconds() if _at_end else stream_position


func duration_seconds() -> float:
	return get_stream_length()


func _process(_delta: float) -> void:
	if _process_id < 0 or OS.is_process_running(_process_id):
		return
	var exit_code := OS.get_process_exit_code(_process_id)
	_process_id = -1
	set_process(false)
	if exit_code != 0 or not FileAccess.file_exists(_preview_path):
		_fail_preview("Could not prepare this clip. Check that FFmpeg supports Theora and Vorbis.")
		return
	var encoded := FileAccess.open(_preview_path, FileAccess.READ)
	if encoded == null:
		_fail_preview("Could not read the temporary clip preview.")
		return
	var preview_bytes := encoded.get_length()
	encoded.close()
	if preview_bytes >= MAX_PREVIEW_BYTES:
		_fail_preview("The temporary preview reached its size limit. Open the original MP4 to watch it.")
		return
	stream = ResourceLoader.load(_preview_path, "VideoStreamTheora", ResourceLoader.CACHE_MODE_IGNORE) as VideoStream
	if stream == null or duration_seconds() <= 0.0:
		_fail_preview("Could not play the temporary clip preview.")
		return
	paused = false
	play()
	status_changed.emit("")
	playback_changed.emit(true)


func _on_finished() -> void:
	_at_end = true
	playback_changed.emit(false)


func _fail_preview(message: String) -> void:
	_clear_preview()
	playback_changed.emit(false)
	status_changed.emit(message)


func _clear_preview() -> void:
	set_process(false)
	if _process_id >= 0 and OS.is_process_running(_process_id):
		OS.kill(_process_id)
	_process_id = -1
	stream = null
	_at_end = false
	var path := _preview_path
	_preview_path = ""
	if not path.is_empty() and DirAccess.remove_absolute(path) != OK and is_inside_tree():
		# A canceled FFmpeg process may briefly keep its output file open on Windows.
		get_tree().create_timer(0.25).timeout.connect(func() -> void: DirAccess.remove_absolute(path))


func _exit_tree() -> void:
	_clear_preview()


static func _preview_arguments(source: String, destination: String) -> PackedStringArray:
	return PackedStringArray([
		"-nostdin", "-v", "error", "-y", "-threads", "2", "-filter_threads", "2",
		"-i", ProjectSettings.globalize_path(source), "-map", "0:v:0", "-map", "0:a:0?",
		"-vf", "scale=w='min(iw,1920)':h='min(ih,1080)':force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1",
		"-fpsmax", "30", "-c:v", "libtheora", "-speed_level", "2", "-g", "30", "-q:v", "7", "-pix_fmt", "yuv420p",
		"-c:a", "libvorbis", "-q:a", "4", "-fs", str(MAX_PREVIEW_BYTES), ProjectSettings.globalize_path(destination),
	])
