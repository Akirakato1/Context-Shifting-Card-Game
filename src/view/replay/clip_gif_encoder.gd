extends Node

signal finished(error: Error, gif_path: String)
signal status_changed(message: String)

const ReplayMedia := preload("res://src/view/replay/replay_media.gd")
const MAX_GIF_BYTES := 20_000_000
# FFmpeg can stop at its output limit and still exit successfully. Keep that limit higher
# than the acceptance threshold so a file shortened by the limit cannot be accepted.
const ENCODE_CUTOFF_BYTES := MAX_GIF_BYTES + 1_000_000
const FRAME_RATES := [30, 29, 28, 26, 24, 22, 20, 18, 16, 14, 12, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1]
const FIT_FRAME := (
	"scale=w='trunc(min(1920,1080*dar)/2)*2':h='trunc(min(1080,1920/dar)/2)*2':flags=lanczos,"
	+ "setsar=1,pad=1920:1080:(ow-iw)/2:(oh-ih)/2"
)

var _process_id := -1
var _encoder := ""
var _source_path := ""
var _palette_path := ""
var _gif_path := ""
var _rate_index := -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)


static func supported() -> bool:
	return ReplayMedia.supported()


func start(mp4_path: String) -> Error:
	if _process_id >= 0:
		return ERR_BUSY
	if not is_inside_tree():
		return ERR_UNCONFIGURED
	if mp4_path.is_empty() or not FileAccess.file_exists(mp4_path):
		return ERR_FILE_NOT_FOUND
	_encoder = ReplayMedia._find_encoder()
	if _encoder.is_empty():
		return ERR_UNAVAILABLE
	_source_path = ProjectSettings.globalize_path(mp4_path)
	_palette_path = _make_temp("png")
	_gif_path = _make_temp("gif")
	if _palette_path.is_empty() or _gif_path.is_empty():
		_reset()
		return ERR_CANT_CREATE
	var error := _launch(_palette_arguments(), "Building the GIF palette…")
	if error != OK:
		_reset()
	return error


func cancel() -> void:
	if _process_id >= 0:
		_complete(ERR_SKIP, "GIF export canceled.")


func _process(_delta: float) -> void:
	if _process_id < 0 or OS.is_process_running(_process_id):
		return
	var exit_code := OS.get_process_exit_code(_process_id)
	_process_id = -1
	if exit_code != 0:
		_complete(ERR_CANT_CREATE, "FFmpeg could not encode this clip as a GIF.")
		return
	if _rate_index < 0:
		if FileAccess.get_size(_palette_path) <= 0:
			_complete(ERR_CANT_CREATE, "FFmpeg did not create a GIF palette.")
			return
		_encode_next_rate()
		return
	var byte_count := FileAccess.get_size(_gif_path)
	if byte_count <= 0:
		_complete(ERR_CANT_CREATE, "FFmpeg did not create a GIF.")
	elif byte_count < MAX_GIF_BYTES:
		_complete(OK, "GIF ready at %d FPS." % FRAME_RATES[_rate_index])
	else:
		_encode_next_rate()


func _encode_next_rate() -> void:
	_rate_index += 1
	if _rate_index >= FRAME_RATES.size():
		_complete(ERR_OUT_OF_MEMORY, "This full clip could not fit in a 20 MB GIF.")
		return
	var rate: int = FRAME_RATES[_rate_index]
	var error := _launch(_gif_arguments(rate), "Encoding the full clip at %d FPS…" % rate)
	if error != OK:
		_complete(error, "Could not start FFmpeg to encode the GIF.")


func _launch(arguments: PackedStringArray, message: String) -> Error:
	_process_id = OS.create_process(_encoder, arguments)
	if _process_id < 0:
		return ERR_CANT_FORK
	set_process(true)
	status_changed.emit(message)
	return OK


func _complete(error: Error, message: String) -> void:
	var output := _gif_path if error == OK else ""
	if error == OK:
		_gif_path = ""
	_reset()
	status_changed.emit(message)
	finished.emit(error, output)


func _reset() -> void:
	set_process(false)
	if _process_id >= 0 and OS.is_process_running(_process_id):
		OS.kill(_process_id)
	_process_id = -1
	_encoder = ""
	_source_path = ""
	_rate_index = -1
	_remove_temp(_palette_path)
	_remove_temp(_gif_path)
	_palette_path = ""
	_gif_path = ""


func _exit_tree() -> void:
	_reset()


func _remove_temp(path: String) -> void:
	if not path.is_empty() and DirAccess.remove_absolute(path) != OK and is_inside_tree():
		# A canceled FFmpeg process can briefly hold the temporary file open on Windows.
		get_tree().create_timer(0.25).timeout.connect(func() -> void: DirAccess.remove_absolute(path))


static func _make_temp(extension: String) -> String:
	var temporary := FileAccess.create_temp(FileAccess.WRITE, "zeitklus-share-", extension, true)
	if temporary == null:
		return ""
	var path := temporary.get_path_absolute()
	temporary.close()
	return path


func _palette_arguments() -> PackedStringArray:
	return PackedStringArray([
		"-nostdin", "-v", "error", "-xerror", "-y", "-threads", "2", "-filter_threads", "2",
		"-i", _source_path, "-map", "0:v:0", "-vf",
		"fps=15:start_time=0:eof_action=pass,%s,palettegen=stats_mode=diff:max_colors=64:reserve_transparent=1" % FIT_FRAME,
		"-frames:v", "1", "-threads", "2", "-update", "1", _palette_path,
	])


func _gif_arguments(rate: int) -> PackedStringArray:
	return PackedStringArray([
		"-nostdin", "-v", "error", "-xerror", "-y", "-threads", "2", "-filter_complex_threads", "2",
		"-i", _source_path, "-i", _palette_path, "-filter_complex",
		"[0:v:0]fps=%d:start_time=0:eof_action=pass,%s[video];[video][1:v:0]paletteuse=dither=none:diff_mode=rectangle[gif]"
		% [rate, FIT_FRAME],
		"-map", "[gif]", "-gifflags", "+offsetting+transdiff", "-fs", str(ENCODE_CUTOFF_BYTES), _gif_path,
	])
