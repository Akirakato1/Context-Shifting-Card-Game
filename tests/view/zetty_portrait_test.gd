extends "res://tests/test_case.gd"

const AvatarCatalog = preload("res://src/view/common/avatar_catalog.gd")
const Types = preload("res://src/core/common/game_types.gd")
const SEAT = preload("res://src/view/match/player_seat.tscn")


func test_every_playable_avatar_has_a_portrait_nose_coordinate() -> void:
	for id in Types.AVATAR_IDS:
		assert_true(AvatarCatalog.NOSES.has(id), "%s needs a nose coordinate." % id)
		var uv := AvatarCatalog.nose_position(id, &"top")
		assert_true(Rect2(Vector2.ZERO, Vector2.ONE).has_point(uv))


func test_each_portrait_has_a_maximum_size_face_crop_at_the_game_aspect_ratio() -> void:
	var aspect := float(ProjectSettings.get_setting("display/window/size/viewport_width")) / float(
		ProjectSettings.get_setting("display/window/size/viewport_height")
	)
	assert_eq(AvatarCatalog.FRONT_FACE_CROPS.size(), Types.AVATAR_IDS.size())
	assert_eq(AvatarCatalog.SIDE_FACE_CROPS.size(), AvatarCatalog.SIDE.size())
	for id in Types.AVATAR_IDS:
		assert_true(AvatarCatalog.FRONT_FACE_CROPS.has(id))
		_check_face_crop(id, &"top", aspect)
	for id in AvatarCatalog.SIDE:
		assert_true(AvatarCatalog.SIDE_FACE_CROPS.has(id))
		_check_face_crop(id, &"left", aspect)
		assert_eq(AvatarCatalog.portrait_face_crop(id, &"left"), AvatarCatalog.portrait_face_crop(id, &"right"))
		assert_ne(AvatarCatalog.portrait_face_crop(id), AvatarCatalog.portrait_face_crop(id, &"right"))


func _check_face_crop(id: String, side: StringName, aspect: float) -> void:
	var uv := AvatarCatalog.portrait_face_crop(id, side)
	assert_true(Rect2(Vector2.ZERO, Vector2.ONE).encloses(uv))
	assert_true(uv.has_point(AvatarCatalog.nose_position(id, side)))
	var texture := AvatarCatalog.seat_texture(id, side)
	if texture is AnimatedTexture:
		for frame in texture.frames:
			_check_face_crop_size(uv.size, texture.get_frame_texture(frame).get_size(), aspect)
	else:
		_check_face_crop_size(uv.size, texture.get_size(), aspect)


func _check_face_crop_size(uv_size: Vector2, texture_size: Vector2, aspect: float) -> void:
	var crop_size := uv_size * texture_size
	assert_true(is_equal_approx(crop_size.x / crop_size.y, aspect))
	assert_true(is_equal_approx(crop_size.x, minf(texture_size.x, texture_size.y * aspect)))


func test_clown_nose_follows_side_portrait_mirroring_and_hides_on_toggle_off() -> void:
	var left := _seat(&"left")
	var right := _seat(&"right")
	var player := {"active": true, "name": "Player", "player_id": "p1", "avatar_id": "avatar_1", "zetty_enabled": true}
	left.render(player, Types.Phase.HAND_PLAY, true, false, Types.VictoryMode.SCORE_RACE)
	right.render(player, Types.Phase.HAND_PLAY, false, true, Types.VictoryMode.SCORE_RACE)
	await Engine.get_main_loop().process_frame

	var left_nose := left.get_node_or_null("Avatar/Portrait/ClownNose") as Control
	var right_nose := right.get_node_or_null("Avatar/Portrait/ClownNose") as Control
	assert_true(left_nose != null and right_nose != null)
	if left_nose != null and right_nose != null:
		assert_true(left_nose.is_visible_in_tree() and right_nose.is_visible_in_tree())
		var left_center := left_nose.get_rect().get_center()
		var right_center := right_nose.get_rect().get_center()
		var portrait_width := (left_nose.get_parent() as Control).size.x
		assert_true(is_equal_approx(left_center.x + right_center.x, portrait_width))
		assert_true(is_equal_approx(left_center.y, right_center.y))
		assert_true(left_nose.size.x > 0)
		player.zetty_enabled = false
		left.render(player, Types.Phase.HAND_PLAY, true, false, Types.VictoryMode.SCORE_RACE)
		assert_false(left_nose.is_visible_in_tree())
	left.free()
	right.free()


func _seat(side: StringName) -> PlayerSeat:
	var seat := SEAT.instantiate() as PlayerSeat
	seat.seat_position = side
	Engine.get_main_loop().root.add_child(seat)
	return seat
