extends RefCounted

const MAX_SEGMENTS := 512
const UPDATE_INTERVAL_MSEC := 100
const MAX_ENCODED_SIZE := ceili(float(MAX_SEGMENTS * 8) / 3.0) * 4
const COORDINATE_RANGE := 65535.0
const PEN_WIDTH := 5.0
const ERASER_WIDTH := PEN_WIDTH * 1.5
static var _base64 := RegEx.create_from_string("\\A[A-Za-z0-9+/]+={0,2}\\z")


static func encode(points: PackedVector2Array) -> String:
	if points.is_empty():
		return ""
	var bytes := PackedByteArray()
	bytes.resize(points.size() * 4)
	for index in points.size():
		var point := points[index].clamp(Vector2.ZERO, Vector2.ONE)
		bytes.encode_u16(index * 4, roundi(point.x * COORDINATE_RANGE))
		bytes.encode_u16(index * 4 + 2, roundi(point.y * COORDINATE_RANGE))
	return Marshalls.raw_to_base64(bytes)


static func decode(encoded: String) -> PackedVector2Array:
	if not valid_encoding(encoded):
		return PackedVector2Array()
	var bytes := Marshalls.base64_to_raw(encoded)
	var points := PackedVector2Array()
	for offset in range(0, bytes.size(), 4):
		points.append(Vector2(bytes.decode_u16(offset), bytes.decode_u16(offset + 2)) / COORDINATE_RANGE)
	return points


static func valid_encoding(encoded: String) -> bool:
	if encoded.is_empty():
		return true
	if encoded.length() > MAX_ENCODED_SIZE or encoded.length() % 4 != 0 or _base64.search(encoded) == null:
		return false
	var bytes := Marshalls.base64_to_raw(encoded)
	return (
		not bytes.is_empty() and bytes.size() % 8 == 0 and bytes.size() <= MAX_SEGMENTS * 8
		and Marshalls.raw_to_base64(bytes) == encoded
	)


# The visible eraser stroke is 1.5× as wide as the pen. Extend the cut by the
# ink radius so the rounded ends of the retained line stay outside the eraser.
static func erase_segment(
	first: Vector2, last: Vector2, from: Vector2, to: Vector2, scale: float
) -> PackedVector2Array:
	var radius := (ERASER_WIDTH + PEN_WIDTH) * 0.5 * scale
	var sweep := Rect2(from.min(to), (to - from).abs()).grow(radius)
	if not sweep.intersects(Rect2(first.min(last), (last - first).abs()), true):
		return PackedVector2Array([first, last])
	var nearest := Geometry2D.get_closest_points_between_segments(first, last, from, to)
	var radius_squared := radius * radius
	if nearest[0].distance_squared_to(nearest[1]) >= radius_squared:
		return PackedVector2Array([first, last])
	var remainder := PackedVector2Array()
	if _distance_squared(first, from, to) > radius_squared:
		remainder.append(first)
		remainder.append(_find_erase_edge(first, nearest[0], from, to, radius_squared))
	if _distance_squared(last, from, to) > radius_squared:
		remainder.append(_find_erase_edge(last, nearest[0], from, to, radius_squared))
		remainder.append(last)
	return remainder


static func _distance_squared(point: Vector2, from: Vector2, to: Vector2) -> float:
	return point.distance_squared_to(Geometry2D.get_closest_point_to_segment(point, from, to))


static func _find_erase_edge(outside: Vector2, inside: Vector2, from: Vector2, to: Vector2, radius: float) -> Vector2:
	for _step in 10:
		var middle := outside.lerp(inside, 0.5)
		if _distance_squared(middle, from, to) > radius:
			outside = middle
		else:
			inside = middle
	return outside
