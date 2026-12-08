extends Node

signal status_changed(message: String)
signal finished(clip_id: String, url: String, error_message: String)

const Library := preload("res://src/view/replay/replay_library.gd")
const Encoder := preload("res://src/view/replay/clip_gif_encoder.gd")
const CATBOX_API := "https://catbox.moe/user/api.php"

var _encoder := Encoder.new()
var _request := HTTPRequest.new()
var _library: Library
var _clip_id := ""


func _ready() -> void:
	add_child(_encoder)
	_encoder.status_changed.connect(status_changed.emit)
	_encoder.finished.connect(_on_encoded)
	_request.use_threads = true
	_request.timeout = 180.0
	_request.max_redirects = 0
	_request.body_size_limit = 4096
	add_child(_request)
	_request.request_completed.connect(_on_uploaded)


static func supported() -> bool:
	return Encoder.supported()


func busy() -> bool:
	return not _clip_id.is_empty()


func start(library: Library, clip_id: String) -> Error:
	if busy():
		return ERR_BUSY
	if not is_node_ready() or library == null:
		return ERR_UNCONFIGURED
	var metadata := library.metadata("clip", clip_id)
	if metadata.is_empty():
		return ERR_FILE_NOT_FOUND
	if metadata.has("share_url"):
		return ERR_ALREADY_EXISTS
	_library = library
	_clip_id = clip_id
	var error := _encoder.start(library.clip_path(clip_id))
	if error != OK:
		_clear_job()
	return error


func _on_encoded(error: Error, gif_path: String) -> void:
	if error != OK:
		if error == ERR_OUT_OF_MEMORY:
			_finish("", "This clip is too long to fit under 20 MB at 1080p.")
		else:
			_finish("", "Could not convert this clip to GIF. Check your FFmpeg installation and available disk space.")
		return
	var gif := _read_gif(gif_path)
	DirAccess.remove_absolute(gif_path)
	if gif.is_empty():
		_finish("", "The GIF is unreadable or exceeds the 20 MB limit.")
		return
	var boundary := "ZeitklusGif" + Library.new_id()
	var headers := PackedStringArray(["Content-Type: multipart/form-data; boundary=" + boundary])
	var result := _request.request_raw(CATBOX_API, headers, HTTPClient.METHOD_POST, _multipart_body(gif, boundary))
	if result != OK:
		_finish("", "Could not start the Catbox upload. Try again.")
		return
	status_changed.emit("Uploading GIF to Catbox…")


func _on_uploaded(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var url := _response_url(result, code, body)
	if url.is_empty():
		if result == HTTPRequest.RESULT_TIMEOUT:
			_finish("", "Catbox did not respond in time. Try again.")
		elif result != HTTPRequest.RESULT_SUCCESS:
			_finish("", "Could not reach Catbox. Check your connection and try again.")
		elif code != HTTPClient.RESPONSE_OK:
			_finish("", "Catbox rejected the upload (HTTP %d). Try again later." % code)
		else:
			_finish("", "Catbox did not return a GIF link.")
		return
	var saved := _library.save_clip_share_url(_clip_id, url)
	_finish(url, "Catbox uploaded the GIF, but the link could not be saved. Copy it before leaving." if saved != OK else "")


func _finish(url: String, error: String) -> void:
	var clip_id := _clip_id
	_clear_job()
	finished.emit(clip_id, url, error)


func _clear_job() -> void:
	_library = null
	_clip_id = ""


static func _read_gif(path: String) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var size := file.get_length()
	if size < 14 or size >= Encoder.MAX_GIF_BYTES:
		return PackedByteArray()
	var gif := file.get_buffer(size)
	if (
		gif.size() != size or gif.slice(0, 6).get_string_from_ascii() not in ["GIF87a", "GIF89a"]
		or gif.decode_u16(6) != 1920 or gif.decode_u16(8) != 1080 or gif[-1] != 0x3b
	):
		return PackedByteArray()
	return gif


static func _multipart_body(gif: PackedByteArray, boundary: String) -> PackedByteArray:
	var delimiter := "--" + boundary
	var body := (
		delimiter + "\r\nContent-Disposition: form-data; name=\"reqtype\"\r\n\r\nfileupload\r\n"
		+ delimiter + "\r\nContent-Disposition: form-data; name=\"fileToUpload\"; filename=\"zeitklus.gif\"\r\n"
		+ "Content-Type: image/gif\r\n\r\n"
	).to_ascii_buffer()
	body.append_array(gif)
	body.append_array(("\r\n" + delimiter + "--\r\n").to_ascii_buffer())
	return body


static func _response_url(result: int, code: int, body: PackedByteArray) -> String:
	if result != HTTPRequest.RESULT_SUCCESS or code != HTTPClient.RESPONSE_OK:
		return ""
	var url := body.get_string_from_utf8().strip_edges()
	return url if Library.valid_clip_share_url(url) else ""
