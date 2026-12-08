extends RefCounted

const MAX_MATCHES := 10
const MAX_ARCHIVE_BYTES := 8 * 1024 * 1024
const MAX_EXPANDED_BYTES := 64 * 1024 * 1024
const MAGIC := "ZRP1"

static var default_directory := "user://replays"
static var _catbox_gif_url := RegEx.create_from_string("\\Ahttps://files\\.catbox\\.moe/[A-Za-z0-9]{1,32}\\.gif\\z")

var _directory: String


func _init(directory := "") -> void:
	_directory = default_directory if directory.is_empty() else directory


static func new_id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


static func valid_id(id: String) -> bool:
	return id.length() == 32 and id.is_valid_hex_number(false)


static func valid_clip_share_url(url: String) -> bool:
	return _catbox_gif_url.search(url) != null


static func encode(record: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(record)
	if raw.size() > MAX_EXPANDED_BYTES:
		return PackedByteArray()
	var packed := raw.compress(FileAccess.COMPRESSION_ZSTD)
	if packed.is_empty() or packed.size() + 8 > MAX_ARCHIVE_BYTES:
		return PackedByteArray()
	var bytes := MAGIC.to_ascii_buffer()
	bytes.resize(8)
	bytes.encode_u32(4, raw.size())
	bytes.append_array(packed)
	return bytes


static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= 8 or bytes.size() > MAX_ARCHIVE_BYTES or bytes.slice(0, 4).get_string_from_ascii() != MAGIC:
		return {}
	var size := bytes.decode_u32(4)
	if size == 0 or size > MAX_EXPANDED_BYTES:
		return {}
	var raw := bytes.slice(8).decompress(size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != size:
		return {}
	var record: Variant = bytes_to_var(raw)
	if not record is Dictionary or record.get("version") != 1:
		return {}
	if not record.get("header") is Dictionary or not record.get("timeline") is Array:
		return {}
	if not valid_id(str(record.header.get("id", ""))) or record.timeline.is_empty():
		return {}
	# The first state is a complete checkpoint. Reject malformed records before presenting them.
	if not record.timeline[0] is Array or record.timeline[0].size() != 3 or record.timeline[0][1] != "state":
		return {}
	for entry: Variant in record.timeline:
		if (
			not entry is Array or entry.size() != 3 or not entry[0] is int or entry[0] < 0
			or entry[1] not in ["state", "view", "tomato", "piano", "pen"] or not entry[2] is Dictionary
		):
			return {}
	return record


func save_match(bytes: PackedByteArray, player_id: String, record: Dictionary = {}) -> Error:
	if record.is_empty():
		record = decode(bytes)
	if record.is_empty():
		return ERR_INVALID_DATA
	var row: Dictionary = record.header.duplicate(true)
	var id := str(row.id)
	if not valid_id(id):
		return ERR_INVALID_DATA
	if FileAccess.file_exists(_file("match", id, "zrp")) and not metadata("match", id).is_empty():
		return OK
	var result := _write(_file("match", id, "zrp"), bytes)
	if result != OK:
		return result
	row["player_id"] = player_id
	row["favorite"] = false
	result = _write_metadata("match", row)
	if result == OK:
		_trim_matches()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_file("match", id, "zrp")))
	return result


func load_match(id: String) -> Dictionary:
	if not valid_id(id):
		return {}
	var file := FileAccess.open(_file("match", id, "zrp"), FileAccess.READ)
	if file == null or file.get_length() > MAX_ARCHIVE_BYTES:
		return {}
	var result := decode(file.get_buffer(file.get_length()))
	if not result.is_empty():
		result["player_id"] = metadata("match", id).get("player_id", "")
	return result


func entries(kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if kind not in ["match", "clip"]:
		return result
	var folder := DirAccess.open(_directory.path_join(kind))
	if folder == null:
		return result
	for name: String in folder.get_files():
		if name.get_extension() != "json":
			continue
		var id := name.get_basename()
		var row := metadata(kind, id)
		var extension := "zrp" if kind == "match" else "mp4"
		if not row.is_empty() and FileAccess.file_exists(_file(kind, id, extension)):
			result.append(row)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_time := float(a.get("created", 0))
		var b_time := float(b.get("created", 0))
		return str(a.id) > str(b.id) if a_time == b_time else a_time > b_time
	)
	return result


func metadata(kind: String, id: String) -> Dictionary:
	if kind not in ["match", "clip"] or not valid_id(id):
		return {}
	var path := _file(kind, id, "json")
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 64 * 1024:
		return {}
	var row: Variant = JSON.parse_string(file.get_as_text())
	if not row is Dictionary or row.get("id") != id:
		return {}
	if kind == "clip" and row.has("share_url"):
		if not row.share_url is String or not valid_clip_share_url(row.share_url):
			row.erase("share_url")
	return row


func favorite(kind: String, id: String, enabled: bool) -> Error:
	var row := metadata(kind, id)
	if row.is_empty():
		return ERR_DOES_NOT_EXIST
	row["favorite"] = enabled
	var result := _write_metadata(kind, row)
	if result == OK and kind == "match" and not enabled:
		_trim_matches()
	return result


func rename_clip(id: String, title: String) -> Error:
	var row := metadata("clip", id)
	if row.is_empty():
		return ERR_DOES_NOT_EXIST
	title = title.strip_edges().left(120)
	if title.is_empty():
		return ERR_INVALID_PARAMETER
	row["title"] = title
	return _write_metadata("clip", row)


func save_clip_share_url(id: String, url: String) -> Error:
	if not valid_clip_share_url(url):
		return ERR_INVALID_DATA
	var row := metadata("clip", id)
	if row.is_empty() or not FileAccess.file_exists(clip_path(id)):
		return ERR_FILE_NOT_FOUND
	row["share_url"] = url
	return _write_metadata("clip", row)


func remove(kind: String, id: String) -> Error:
	if metadata(kind, id).is_empty():
		return ERR_DOES_NOT_EXIST
	var extension := "zrp" if kind == "match" else "mp4"
	var data := _file(kind, id, extension)
	if FileAccess.file_exists(data):
		var result := DirAccess.remove_absolute(ProjectSettings.globalize_path(data))
		if result != OK:
			return result
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(_file(kind, id, "json")))


func clip_path(id: String, pending := false) -> String:
	if not valid_id(id):
		return ""
	return _file("clip", id, "pending.mp4" if pending else "mp4")


func clip_pending_path(id: String) -> String:
	var path := clip_path(id, true)
	if path.is_empty() or DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir())) != OK:
		return ""
	return path


func complete_clip(id: String, title: String) -> Error:
	if not valid_id(id):
		return ERR_INVALID_PARAMETER
	var source := ProjectSettings.globalize_path(clip_path(id, true))
	var destination := ProjectSettings.globalize_path(clip_path(id))
	var result := DirAccess.rename_absolute(source, destination)
	if result != OK:
		return result
	result = _write_metadata("clip", {
		"id": id, "created": Time.get_unix_time_from_system(), "title": title.left(120), "favorite": false,
	})
	if result != OK:
		DirAccess.remove_absolute(destination)
	return result


func _file(kind: String, id: String, extension: String) -> String:
	return _directory.path_join(kind).path_join(id + "." + extension)


func _write_metadata(kind: String, row: Dictionary) -> Error:
	return _write(_file(kind, str(row.id), "json"), JSON.stringify(row).to_utf8_buffer())


func _write(path: String, bytes: PackedByteArray) -> Error:
	var absolute := ProjectSettings.globalize_path(path)
	var directory_result := DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	if directory_result != OK:
		return directory_result
	var temporary := absolute + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(bytes)
	var result := file.get_error()
	file.close()
	if result == OK:
		result = DirAccess.rename_absolute(temporary, absolute)
	if result != OK and FileAccess.file_exists(temporary):
		DirAccess.remove_absolute(temporary)
	return result


func _trim_matches() -> void:
	var unstarred := 0
	for row: Dictionary in entries("match"):
		if bool(row.get("favorite", false)):
			continue
		unstarred += 1
		if unstarred > MAX_MATCHES:
			remove("match", str(row.id))
