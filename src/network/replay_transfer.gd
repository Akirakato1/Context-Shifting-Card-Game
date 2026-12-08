extends RefCounted

const CHUNK_BYTES := 12 * 1024
const PACKET_BYTES_LIMIT := 18 * 1024
const MAX_BYTES := 8 * 1024 * 1024
const SEND_INTERVAL_MSEC := 50

var _id := ""
var _size := 0
var _buffer := PackedByteArray()


static func chunk(id: String, archive: PackedByteArray, offset: int) -> Dictionary:
	return {
		"id": id, "size": archive.size(), "offset": offset,
		"data": Marshalls.raw_to_base64(archive.slice(offset, mini(offset + CHUNK_BYTES, archive.size()))),
	}


func active() -> bool:
	return not _id.is_empty()


func accept(payload: Dictionary) -> PackedByteArray:
	var id: Variant = payload.get("id")
	var total: Variant = payload.get("size")
	var offset: Variant = payload.get("offset")
	var data: Variant = payload.get("data")
	if (
		not id is String or id.length() != 32 or not id.is_valid_hex_number(false)
		or not total is int or total <= 0 or total > MAX_BYTES
		or not offset is int or offset < 0 or offset >= total
		or not data is String or data.length() > CHUNK_BYTES * 4 / 3
	):
		return PackedByteArray()
	if offset == 0:
		_buffer.clear()
		_id = id
		_size = total
	if id != _id or total != _size or offset != _buffer.size():
		return PackedByteArray()
	var bytes := Marshalls.base64_to_raw(data)
	if bytes.size() != mini(CHUNK_BYTES, total - offset):
		return PackedByteArray()
	_buffer.append_array(bytes)
	if _buffer.size() != _size:
		return PackedByteArray()
	var archive := _buffer
	_buffer = PackedByteArray()
	_id = ""
	_size = 0
	return archive
