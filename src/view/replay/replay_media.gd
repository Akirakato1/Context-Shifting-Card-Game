extends Node

signal finished(error: Error, clip_id: String)

const ReplayLibrary := preload("res://src/view/replay/replay_library.gd")
const CAPTURE_SIZE := Vector2i(1920, 1080)
const CAPTURE_FPS := 30
const AUDIO_RATE := 48000
const MAX_CAPTURE_BYTES := 1024 * 1024 * 1024
const MAX_CATCH_UP_FRAMES := 2 * CAPTURE_FPS

var _library: ReplayLibrary
var _clip_id := ""
var _title := ""
var _pending_path := ""
var _scratch: PackedStringArray
var _encoder := ""
var _encoder_pid := -1
var _cancel_requested := false

var _viewport: Viewport
var _started_usec := 0
var _frames_written := 0
var _last_frame: PackedByteArray
var _audio_rate := 0
var _audio_capture: AudioEffectCapture
var _video_file: FileAccess
var _audio_file: FileAccess
var _video_path := ""
var _audio_path := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)


static func supported() -> bool:
	return not _find_encoder().is_empty()


static func unsupported_reason() -> String:
	if OS.has_feature("web"):
		return "Use the Windows or macOS build to create or merge MP4 clips."
	return "Install FFmpeg with libx264 and add it to PATH, or set ZEITKLUS_FFMPEG to its executable."


static func failure_message(error: Error) -> String:
	match error:
		ERR_TIMEOUT:
			return "Recording stopped after the game was suspended."
		ERR_OUT_OF_MEMORY:
			return "This clip reached the 1 GB temporary recording limit."
		ERR_CANT_CREATE:
			return "Could not save the clip. Check free disk space and FFmpeg's libx264 support."
		_:
			return error_string(error)


static func open_clip(library: ReplayLibrary, id: String) -> Error:
	var path := library.clip_path(id)
	if path.is_empty() or not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	if OS.has_feature("web"):
		var title := str(library.metadata("clip", id).get("title", "Zeitklus highlight")).validate_filename()
		if not title.to_lower().ends_with(".mp4"):
			title += ".mp4"
		JavaScriptBridge.download_buffer(FileAccess.get_file_as_bytes(path), title, "video/mp4")
		return OK
	return OS.shell_open(ProjectSettings.globalize_path(path))


func busy() -> bool:
	return not _clip_id.is_empty()


func start_capture(viewport: Viewport, library: ReplayLibrary, title: String) -> Error:
	if not is_instance_valid(viewport) or not viewport.is_inside_tree():
		return ERR_INVALID_PARAMETER
	var result := _reserve_clip(library, title, "Round highlight")
	if result != OK:
		return result
	_video_path = _scratch_path("mjpeg")
	_audio_path = _scratch_path("f32le")
	_video_file = FileAccess.open(_video_path, FileAccess.WRITE)
	if _video_file == null:
		return _end_job(FileAccess.get_open_error())
	_audio_file = FileAccess.open(_audio_path, FileAccess.WRITE)
	if _audio_file == null:
		return _end_job(FileAccess.get_open_error())
	_audio_rate = int(AudioServer.get_mix_rate())
	_audio_capture = AudioEffectCapture.new()
	_audio_capture.buffer_length = 2.0
	AudioServer.add_bus_effect(0, _audio_capture)
	_viewport = viewport
	_started_usec = Time.get_ticks_usec()
	set_process(true)
	return OK


func finish_capture() -> Error:
	if not busy() or _video_file == null:
		return ERR_UNCONFIGURED
	var error := _capture_available()
	if error != OK:
		return _end_job(error)
	var has_audio := _audio_file.get_position() > 0
	_close_recording()
	if _frames_written == 0:
		return _end_job(ERR_UNAVAILABLE)
	return _start_encoder(_capture_arguments(_video_path, _audio_path, _pending_path, _audio_rate if has_audio else 0))


func merge(library: ReplayLibrary, ordered_clip_ids: Array[String], title: String) -> Error:
	if ordered_clip_ids.size() < 2:
		return ERR_INVALID_PARAMETER
	var manifest := "ffconcat version 1.0\n"
	for id in ordered_clip_ids:
		var path := library.clip_path(id)
		if path.is_empty() or not FileAccess.file_exists(path) or library.metadata("clip", id).is_empty():
			return ERR_FILE_NOT_FOUND
		# The manifest sits alongside the clips. Use only validated library IDs in file directives.
		manifest += "file '%s.mp4'\n" % id
	var result := _reserve_clip(library, title, "Merged highlight")
	if result != OK:
		return result
	var manifest_path := _scratch_path("ffconcat")
	var file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if file == null:
		return _end_job(FileAccess.get_open_error())
	file.store_string(manifest)
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		return _end_job(write_error)
	return _start_encoder(_merge_arguments(manifest_path, _pending_path))


func cancel() -> void:
	if not busy():
		return
	if _encoder_pid >= 0 and OS.is_process_running(_encoder_pid):
		_cancel_requested = true
		OS.kill(_encoder_pid)
		return
	_end_job(ERR_SKIP)


func _process(_delta: float) -> void:
	if _video_file != null:
		var error := _capture_available()
		if error != OK:
			_end_job(error)
	elif _encoder_pid >= 0 and not OS.is_process_running(_encoder_pid):
		var exit_code := OS.get_process_exit_code(_encoder_pid)
		_encoder_pid = -1
		if _cancel_requested:
			_end_job(ERR_SKIP)
		elif exit_code != 0 or not FileAccess.file_exists(_pending_path):
			_end_job(ERR_CANT_CREATE)
		else:
			_end_job(_library.complete_clip(_clip_id, _title))


func _capture_available() -> Error:
	if not is_instance_valid(_viewport) or not _viewport.is_inside_tree():
		return ERR_DOES_NOT_EXIST
	var desired_frames := 1 + floori((Time.get_ticks_usec() - _started_usec) * CAPTURE_FPS / 1000000.0)
	var missing_frames := desired_frames - _frames_written
	if missing_frames > MAX_CATCH_UP_FRAMES:
		return ERR_TIMEOUT
	var audio_frames := _audio_capture.get_frames_available()
	if audio_frames > 0:
		var audio := _audio_capture.get_buffer(audio_frames).to_byte_array()
		if _video_file.get_position() + _audio_file.get_position() + audio.size() > MAX_CAPTURE_BYTES:
			return ERR_OUT_OF_MEMORY
		_audio_file.store_buffer(audio)
		var error := _audio_file.get_error()
		if error != OK:
			return error
	if missing_frames <= 0:
		return OK
	var image := _viewport.get_texture().get_image()
	if image == null or image.is_empty():
		return OK
	if image.get_size() != CAPTURE_SIZE:
		image.resize(CAPTURE_SIZE.x, CAPTURE_SIZE.y, Image.INTERPOLATE_BILINEAR)
	var frame := image.save_jpg_to_buffer(0.88)
	if frame.is_empty():
		return ERR_CANT_CREATE
	var repeated_frame := frame if _last_frame.is_empty() else _last_frame
	var bytes := frame.size() + (missing_frames - 1) * repeated_frame.size()
	if _video_file.get_position() + _audio_file.get_position() + bytes > MAX_CAPTURE_BYTES:
		return ERR_OUT_OF_MEMORY
	# Fill dropped render frames with the most recent image to preserve the audio and action timing.
	while _frames_written < desired_frames - 1:
		_video_file.store_buffer(repeated_frame)
		var error := _video_file.get_error()
		if error != OK:
			return error
		_frames_written += 1
	_video_file.store_buffer(frame)
	_last_frame = frame
	_frames_written += 1
	return _video_file.get_error()


func _reserve_clip(library: ReplayLibrary, title: String, default_title: String) -> Error:
	if busy():
		return ERR_BUSY
	if not is_inside_tree() or library == null:
		return ERR_UNCONFIGURED
	_encoder = _find_encoder()
	if _encoder.is_empty():
		return ERR_UNAVAILABLE
	var id := ReplayLibrary.new_id()
	var pending := library.clip_pending_path(id)
	if pending.is_empty():
		return ERR_CANT_CREATE
	_clip_id = id
	_pending_path = pending
	_library = library
	_title = title.strip_edges().left(120)
	if _title.is_empty():
		_title = default_title
	return OK


func _scratch_path(extension: String) -> String:
	var path := _pending_path.get_basename() + "." + extension
	_scratch.append(path)
	return path


func _start_encoder(arguments: PackedStringArray) -> Error:
	_encoder_pid = OS.create_process(_encoder, arguments)
	if _encoder_pid < 0:
		return _end_job(ERR_CANT_FORK)
	set_process(true)
	return OK


func _end_job(error: Error) -> Error:
	var id := _clip_id if error == OK else ""
	_clear_job()
	finished.emit(error, id)
	return error


func _clear_job() -> void:
	_close_recording()
	for path in _scratch:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if not _pending_path.is_empty() and FileAccess.file_exists(_pending_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_pending_path))
	_scratch.clear()
	_clip_id = ""
	_pending_path = ""
	_library = null
	_encoder_pid = -1
	_cancel_requested = false
	_frames_written = 0
	_last_frame.clear()
	set_process(false)


func _close_recording() -> void:
	if _audio_capture != null:
		for index in AudioServer.get_bus_effect_count(0):
			if AudioServer.get_bus_effect(0, index) == _audio_capture:
				AudioServer.remove_bus_effect(0, index)
				break
		_audio_capture = null
	if _video_file != null:
		_video_file.close()
		_video_file = null
	if _audio_file != null:
		_audio_file.close()
		_audio_file = null
	_viewport = null


func _exit_tree() -> void:
	if _encoder_pid >= 0 and OS.is_process_running(_encoder_pid):
		OS.kill(_encoder_pid)
	_clear_job()


static func _capture_arguments(video: String, audio: String, pending: String, input_rate: int) -> PackedStringArray:
	var arguments := PackedStringArray([
		"-nostdin", "-v", "error", "-y", "-f", "image2pipe", "-framerate", str(CAPTURE_FPS),
		"-vcodec", "mjpeg", "-i", ProjectSettings.globalize_path(video),
	])
	if input_rate > 0:
		arguments.append_array(["-f", "f32le", "-ar", str(input_rate), "-ac", "2", "-i", ProjectSettings.globalize_path(audio)])
	else:
		arguments.append_array(["-f", "lavfi", "-i", "anullsrc=r=%d:cl=stereo" % AUDIO_RATE])
	arguments.append_array([
		"-map", "0:v:0", "-map", "1:a:0",
	])
	arguments.append_array(_mp4_encoding_arguments())
	arguments.append_array(["-af", "apad", "-shortest", ProjectSettings.globalize_path(pending)])
	return arguments


static func _merge_arguments(manifest: String, pending: String) -> PackedStringArray:
	var arguments := PackedStringArray([
		"-nostdin", "-v", "error", "-y", "-f", "concat", "-safe", "1",
		"-i", ProjectSettings.globalize_path(manifest), "-map", "0:v:0", "-map", "0:a:0",
		# Existing highlights may use the original 720p render target.
		"-vf", "scale=%d:%d:flags=lanczos,setsar=1" % [CAPTURE_SIZE.x, CAPTURE_SIZE.y],
	])
	arguments.append_array(_mp4_encoding_arguments())
	arguments.append(ProjectSettings.globalize_path(pending))
	return arguments


static func _mp4_encoding_arguments() -> PackedStringArray:
	return PackedStringArray([
		"-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-pix_fmt", "yuv420p",
		"-threads", "2", "-c:a", "aac", "-b:a", "128k", "-ar", str(AUDIO_RATE),
		"-movflags", "+faststart",
	])


static func _find_encoder() -> String:
	if OS.has_feature("web") or OS.has_feature("mobile"):
		return ""
	var is_windows := OS.has_feature("windows")
	var executable := "ffmpeg.exe" if is_windows else "ffmpeg"
	var override := OS.get_environment("ZEITKLUS_FFMPEG").strip_edges()
	if not override.is_empty() and FileAccess.file_exists(override):
		return override
	var directories := PackedStringArray([OS.get_executable_path().get_base_dir()])
	if is_windows:
		directories.append_array(["C:/ffmpeg", "C:/ffmpeg/bin"])
	else:
		directories.append_array(["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"])
	directories.append_array(OS.get_environment("PATH").split(";" if is_windows else ":", false))
	for directory in directories:
		var path := directory.strip_edges().trim_prefix("\"").trim_suffix("\"").path_join(executable)
		if path.is_absolute_path() and FileAccess.file_exists(path):
			return path
	return ""
