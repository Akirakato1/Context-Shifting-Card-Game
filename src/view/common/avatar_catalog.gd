extends RefCounted

const Types := preload("res://src/core/common/game_types.gd")
const FRONT := {
	"avatar_1": preload("res://assets/artwork/avatar/avatar_1_front.png"),
	"avatar_2": preload("res://assets/artwork/avatar/avatar_2_front.png"),
	"avatar_3": preload("res://assets/artwork/avatar/avatar_front_3.png"),
	"avatar_4": preload("res://assets/artwork/avatar/avatar_4_front.png"),
	"avatar_5": preload("res://assets/artwork/avatar/avatar_5_front.png"),
	"avatar_6": preload("res://assets/artwork/avatar/avatar_6_front.png"),
	"avatar_8": preload("res://assets/artwork/avatar/mascot.tres"),
	"avatar_9": preload("res://assets/artwork/avatar/avatar_9_front.png"),
	"avatar_10": preload("res://assets/artwork/avatar/avatar_10_front.png"),
	"avatar_11": preload("res://assets/artwork/avatar/avatar_11_front.png"),
	"avatar_12": preload("res://assets/artwork/avatar/avatar_12_front.png"),
	"avatar_13": preload("res://assets/artwork/avatar/avatar_13_front.png"),
	"avatar_14": preload("res://assets/artwork/avatar/avatar_14_front.png"),
	"avatar_15": preload("res://assets/artwork/avatar/avatar_15_front.png"),
}
const SIDE := {
	"avatar_1": preload("res://assets/artwork/avatar/avatar_1_side.png"),
	"avatar_2": preload("res://assets/artwork/avatar/avatar_2_side.png"),
}
# Positions are normalized to the full texture, including transparent margins.
const NOSES := {
	"avatar_1": Vector2(0.485, 0.565),
	"avatar_2": Vector2(0.500, 0.478),
	"avatar_3": Vector2(0.495, 0.542),
	"avatar_4": Vector2(0.491, 0.515),
	"avatar_5": Vector2(0.446, 0.632),
	"avatar_6": Vector2(0.444, 0.550),
	"avatar_8": Vector2(0.467, 0.460), # Both mascot frames share this feature position.
	"avatar_9": Vector2(0.535, 0.544),
	"avatar_10": Vector2(0.176, 0.527),
	"avatar_11": Vector2(0.112, 0.536),
	"avatar_12": Vector2(0.606, 0.727),
	"avatar_13": Vector2(0.505, 0.575),
	"avatar_14": Vector2(0.501, 0.568),
	"avatar_15": Vector2(0.389, 0.488),
}
const SIDE_NOSES := {
	"avatar_1": Vector2(0.365, 0.493),
	"avatar_2": Vector2(0.255, 0.456),
}
# The portrait window fits the square textures inside the frame. A full-width
# crop is the largest 16:9 region each texture can supply.
const FRONT_FACE_CROPS := {
	"avatar_1": Rect2(0.0, 0.180, 1.0, 0.5625),
	"avatar_2": Rect2(0.0, 0.190, 1.0, 0.5625),
	"avatar_3": Rect2(0.0, 0.180, 1.0, 0.5625),
	"avatar_4": Rect2(0.0, 0.150, 1.0, 0.5625),
	"avatar_5": Rect2(0.0, 0.245, 1.0, 0.5625),
	"avatar_6": Rect2(0.0, 0.255, 1.0, 0.5625),
	"avatar_8": Rect2(0.0, 0.105, 1.0, 0.5625), # Shared by both animation frames.
	"avatar_9": Rect2(0.0, 0.160, 1.0, 0.5625),
	"avatar_10": Rect2(0.0, 0.180, 1.0, 0.5625),
	"avatar_11": Rect2(0.0, 0.200, 1.0, 0.5625),
	"avatar_12": Rect2(0.0, 0.310, 1.0, 0.5625),
	"avatar_13": Rect2(0.0, 0.270, 1.0, 0.5625),
	"avatar_14": Rect2(0.0, 0.250, 1.0, 0.5625),
	"avatar_15": Rect2(0.0, 0.100, 1.0, 0.5625),
}
const SIDE_FACE_CROPS := {
	"avatar_1": Rect2(0.0, 0.110, 1.0, 0.5625),
	"avatar_2": Rect2(0.0, 0.150, 1.0, 0.5625),
}
const NAMES := {
	"avatar_1": "Max Stirner",
	"avatar_2": "Bernhard Riemann",
	"avatar_3": "John Smith",
	"avatar_4": "Claude-Louis Navier",
	"avatar_5": "Traveler",
	"avatar_6": "Dog",
	"avatar_8": "Aldoro Einstein",
	"avatar_9": "Max Planck",
	"avatar_10": "Chocolate Fish",
	"avatar_11": "Taiyaki",
	"avatar_12": "Glorpicus",
	"avatar_13": "Carl Friedrich Gauss",
	"avatar_14": "Leibniz",
	"avatar_15": "Mocha",
}


static func display_name(id: String) -> String:
	return NAMES.get(Types.canonical_avatar_id(id), "Avatar")


static func front_texture(id: String) -> Texture2D:
	return FRONT.get(Types.canonical_avatar_id(id), FRONT[default_avatar_id(0)])


static func seat_texture(id: String, seat_position: StringName) -> Texture2D:
	if seat_position in [&"left", &"right"] and has_side(id):
		return SIDE[id]
	return front_texture(id)


static func nose_position(id: String, seat_position: StringName) -> Vector2:
	var canonical := Types.canonical_avatar_id(id)
	if seat_position in [&"left", &"right"] and SIDE_NOSES.has(canonical):
		return SIDE_NOSES[canonical]
	return NOSES.get(canonical, NOSES[default_avatar_id(0)])


## Returns the face crop in normalized texture coordinates before any seat mirroring.
static func portrait_face_crop(id: String, seat_position: StringName = &"top") -> Rect2:
	var canonical := Types.canonical_avatar_id(id)
	if seat_position in [&"left", &"right"] and SIDE_FACE_CROPS.has(canonical):
		return SIDE_FACE_CROPS[canonical]
	return FRONT_FACE_CROPS.get(canonical, FRONT_FACE_CROPS[default_avatar_id(0)])


static func has_side(id: String) -> bool:
	return SIDE.has(id)


static func default_avatar_id(seat_index: int) -> String:
	return Types.default_avatar_id(seat_index)
