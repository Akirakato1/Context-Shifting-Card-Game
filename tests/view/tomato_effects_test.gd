extends "res://tests/test_case.gd"

const EFFECTS := "res://src/view/match/tomato_effects.gd"


func test_tomato_throws_land_and_expire_independently() -> void:
	assert_true(FileAccess.file_exists(EFFECTS), "A tomato presentation layer exists")
	if not FileAccess.file_exists(EFFECTS):
		return
	var layer = load(EFFECTS).new()
	Engine.get_main_loop().root.add_child(layer)
	var protected: Array[Rect2] = []
	layer.configure(Rect2(0, 0, 1920, 710), protected)
	layer.throw_at(Vector2(960, 600), Vector2(130, 400), -0.8, true, false, 0, &"left")
	layer._process(0.4)
	layer.throw_at(Vector2(960, 180), Vector2(1410, 500), 0.0, false, false, 1, &"top")
	assert_eq(layer.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	assert_eq(layer._throws.size(), 2)
	assert_false(layer._throws[1].show_flight)
	var first_whoosh: AudioStreamPlayer2D = layer.get_child(0)
	var second_whoosh: AudioStreamPlayer2D = layer.get_child(1)
	assert_eq(first_whoosh.bus, &"Widgets")
	assert_eq(second_whoosh.bus, &"Widgets")
	assert_true(first_whoosh.global_position.x < second_whoosh.global_position.x)
	assert_true(second_whoosh.volume_db < first_whoosh.volume_db)
	assert_true(second_whoosh.pitch_scale < first_whoosh.pitch_scale)
	layer._process(0.35)
	assert_true(layer._throws[0].landed)
	assert_false(layer._throws[1].landed)
	layer._process(0.4)
	assert_true(layer._throws[1].landed)
	layer._process(4.6)
	assert_eq(layer._throws.size(), 1)
	layer._process(0.4)
	assert_eq(layer._throws.size(), 0)
	layer.free()


func test_tomato_clip_regions_preserve_the_table_and_protected_controls() -> void:
	if not FileAccess.file_exists(EFFECTS):
		return
	var layer = load(EFFECTS).new()
	var board := Rect2(0, 0, 1920, 710)
	var protected: Array[Rect2] = [
		Rect2(0, 0, 320, 200), Rect2(280, 120, 230, 130), Rect2(1600, 0, 320, 900),
	]
	layer.configure(board, protected)
	assert_false(layer._draw_regions.is_empty())
	for region: Rect2 in layer._draw_regions:
		assert_true(board.encloses(region))
		for excluded in protected:
			assert_false(excluded.intersects(region))
	assert_true(layer._draw_regions.any(func(region: Rect2): return region.has_point(Vector2(800, 400))))
	layer.free()
