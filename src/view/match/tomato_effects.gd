extends Control

const Preferences := preload("res://src/view/app/gameplay_preferences.gd")
const Types := preload("res://src/core/common/game_types.gd")
const WHOOSH := preload("res://assets/sound_effects/tomato_throw_whoosh.wav")
const SPLATS := [
	preload("res://assets/sound_effects/tomato_splat_01.wav"),
	preload("res://assets/sound_effects/tomato_splat_02.wav"),
]
const SMASH_HOLD_SECONDS := 0.5
const SPLASH_HOLD_SECONDS := 4.0
const FADE_SECONDS := 1.0
const SPLASH_ALPHA := 0.30
const SMASH_ALPHA := 0.50
# The first-person 16:9 impact area is about eleven portrait crops wide.
const FIRST_PERSON_SCALE := 11.0

# Textures can replace each placeholder independently. The same clipping applies to both.
@export var flying_texture: Texture2D
@export var smashed_texture: Texture2D
@export var splash_texture: Texture2D

class TomatoThrow:
	var origin: Vector2
	var impact: Vector2
	var pan: float
	var show_flight: bool
	var first_person: bool
	var variant: int
	var flight_seconds: float
	var elapsed := 0.0
	var landed := false

var _board := Rect2()
var _protected: Array[Rect2] = []
var _draw_regions: Array[Rect2] = []
var _clip_polygons: Array[PackedVector2Array] = []
var _throws: Array[TomatoThrow] = []


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	focus_mode = FOCUS_NONE
	set_process(not _throws.is_empty())


func configure(board_rect: Rect2, protected_rects: Array[Rect2]) -> void:
	if _board == board_rect and _protected == protected_rects:
		return
	_board = board_rect
	_protected.assign(protected_rects)
	_draw_regions.clear()
	_clip_polygons.clear()
	if _board.has_area():
		_draw_regions.append(_board)
	for excluded in _protected:
		var visible: Array[Rect2] = []
		for region in _draw_regions:
			var cut := region.intersection(excluded)
			if not cut.has_area():
				visible.append(region)
				continue
			for part: Rect2 in [
				Rect2(region.position, Vector2(region.size.x, cut.position.y - region.position.y)),
				Rect2(Vector2(region.position.x, cut.end.y), Vector2(region.size.x, region.end.y - cut.end.y)),
				Rect2(Vector2(region.position.x, cut.position.y), Vector2(cut.position.x - region.position.x, cut.size.y)),
				Rect2(Vector2(cut.end.x, cut.position.y), Vector2(region.end.x - cut.end.x, cut.size.y)),
			]:
				if part.has_area():
					visible.append(part)
		_draw_regions = visible
	for region in _draw_regions:
		_clip_polygons.append(PackedVector2Array([
			region.position, Vector2(region.end.x, region.position.y), region.end,
			Vector2(region.position.x, region.end.y),
		]))
	queue_redraw()


func has_active_throws() -> bool:
	return not _throws.is_empty()


func throw_at(
	origin: Vector2, impact: Vector2, pan: float, show_flight: bool,
	first_person := false, variant := 0, source_seat: StringName = &"bottom",
	flight_msec: int = Types.TOMATO_FLIGHT_DEFAULT_MSEC
) -> void:
	var toss := TomatoThrow.new()
	toss.origin = origin
	toss.impact = impact
	toss.pan = clampf(pan, -1.0, 1.0)
	toss.show_flight = show_flight
	toss.first_person = first_person
	toss.variant = posmod(variant, SPLATS.size())
	toss.flight_seconds = flight_msec / 1000.0
	_throws.append(toss)
	var distant := source_seat == &"top"
	_play_sound(WHOOSH, toss.pan, -15.0 if distant else -9.0, 0.87 if distant else 1.0)
	set_process(true)
	queue_redraw()


func _process(delta: float) -> void:
	for index in range(_throws.size() - 1, -1, -1):
		var toss := _throws[index]
		toss.elapsed += delta
		if not toss.landed and toss.elapsed >= toss.flight_seconds:
			toss.landed = true
			_play_sound(SPLATS[toss.variant], toss.pan, -8.0, 1.0)
		if toss.elapsed >= toss.flight_seconds + SPLASH_HOLD_SECONDS + FADE_SECONDS:
			_throws.remove_at(index)
	queue_redraw()
	if _throws.is_empty():
		set_process(false)


func _draw() -> void:
	if _draw_regions.is_empty():
		return
	var radius := minf(_board.size.x * 0.010, _board.size.y * 0.026)
	for toss in _throws:
		if not toss.landed:
			if toss.show_flight:
				_draw_flight(toss, radius)
			continue
		var impact_age := toss.elapsed - toss.flight_seconds
		var hit_radius := radius * (FIRST_PERSON_SCALE if toss.first_person else 1.0)
		var splash_opacity := SPLASH_ALPHA * _opacity(impact_age, SPLASH_HOLD_SECONDS)
		_draw_splash(toss, hit_radius, splash_opacity)
		var smash_opacity := SMASH_ALPHA * _opacity(impact_age, SMASH_HOLD_SECONDS)
		if smash_opacity > 0.0:
			_draw_smash(toss.impact, hit_radius, smash_opacity)


func _draw_flight(toss: TomatoThrow, radius: float) -> void:
	var progress := clampf(toss.elapsed / toss.flight_seconds, 0.0, 1.0)
	var lift := minf(toss.origin.distance_to(toss.impact) * 0.18, _board.size.y * 0.22)
	var center := toss.origin.lerp(toss.impact, progress) - Vector2(0.0, sin(PI * progress) * lift)
	var scale_up := lerpf(0.75, FIRST_PERSON_SCALE * 0.7, progress * progress) if toss.first_person else 1.0
	var r := radius * scale_up
	if _draw_texture_in_regions(flying_texture, center, Vector2(2.2, 2.4) * r, 1.0):
		return
	_draw_ellipse(center, Vector2(1.0, 0.87) * r, Color("db422f"))
	_draw_ellipse(center + Vector2(-0.32, -0.29) * r, Vector2(0.27, 0.16) * r, Color("f5896d"))
	_draw_polygon(PackedVector2Array([
		center + Vector2(-0.49, -0.83) * r, center + Vector2(-0.14, -0.68) * r,
		center + Vector2(0.01, -1.16) * r, center + Vector2(0.15, -0.72) * r,
		center + Vector2(0.54, -0.82) * r, center + Vector2(0.22, -0.51) * r,
		center + Vector2(-0.22, -0.55) * r,
	]), Color("488537"))


func _draw_splash(toss: TomatoThrow, radius: float, alpha: float) -> void:
	var spread := Vector2(5.9, 3.6) * radius
	if _draw_texture_in_regions(splash_texture, toss.impact, spread, alpha):
		return
	var direction := 0.49 * float(toss.variant)
	var pool := PackedVector2Array()
	for index in 24:
		var angle := TAU * float(index) / 24.0
		var edge := 0.62 + 0.24 * sin(angle * 5.0 + direction) + 0.14 * cos(angle * 7.0)
		pool.append(toss.impact + Vector2(cos(angle), sin(angle)) * spread * 0.5 * edge)
	_draw_polygon(pool, Color(0.77, 0.18, 0.09, alpha))
	for index in 5:
		var angle := direction + index * TAU / 5.0
		var offset := Vector2(cos(angle) * 2.3, sin(angle) * 1.6) * radius
		var drop := Vector2(0.24, 0.16) * radius * (1.0 + index * 0.1)
		_draw_ellipse(toss.impact + offset, drop, Color(0.81, 0.21, 0.12, alpha))


func _draw_smash(center: Vector2, radius: float, alpha: float) -> void:
	if _draw_texture_in_regions(smashed_texture, center, Vector2(2.8, 2.0) * radius, alpha):
		return
	# Draw a single silhouette so translucent placeholder layers cannot stack.
	var outline := PackedVector2Array()
	for index in 20:
		var angle := TAU * float(index) / 20.0
		var edge := 0.88 + 0.10 * cos(5.0 * angle) + 0.06 * sin(3.0 * angle)
		outline.append(center + Vector2(1.4 * cos(angle), 0.76 * sin(angle)) * radius * edge)
	_draw_polygon(outline, Color(0.90, 0.24, 0.14, alpha))


func _draw_ellipse(center: Vector2, radius: Vector2, color: Color) -> void:
	var points := PackedVector2Array()
	for index in 16:
		var angle := TAU * float(index) / 16.0
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	_draw_polygon(points, color)


func _draw_polygon(points: PackedVector2Array, color: Color) -> void:
	var bounds := Rect2(points[0], Vector2.ZERO)
	for point in points:
		bounds = bounds.expand(point)
	for index in _draw_regions.size():
		var region := _draw_regions[index]
		if region.encloses(bounds):
			draw_colored_polygon(points, color)
			return
		if region.intersects(bounds):
			for part in Geometry2D.intersect_polygons(points, _clip_polygons[index]):
				draw_colored_polygon(part, color)


func _draw_texture_in_regions(texture: Texture2D, center: Vector2, dimensions: Vector2, alpha: float) -> bool:
	if texture == null:
		return false
	var destination := Rect2(center - dimensions * 0.5, dimensions)
	var uv_scale := texture.get_size() / dimensions
	for region in _draw_regions:
		var visible := region.intersection(destination)
		if visible.has_area():
			var source := Rect2((visible.position - destination.position) * uv_scale, visible.size * uv_scale)
			draw_texture_rect_region(texture, visible, source, Color(1, 1, 1, alpha))
	return true


func _opacity(age: float, hold: float) -> float:
	return 1.0 - clampf((age - hold) / FADE_SECONDS, 0.0, 1.0)


func _play_sound(stream: AudioStreamWAV, pan: float, volume: float, pitch: float) -> void:
	var playback := AudioStreamPlayer2D.new()
	playback.stream = stream
	playback.bus = Preferences.WIDGETS
	playback.volume_db = volume
	playback.pitch_scale = pitch
	playback.attenuation = 0.0
	playback.area_mask = 0
	playback.panning_strength = 4.0
	playback.finished.connect(playback.queue_free)
	add_child(playback)
	# Address the stereo field across the visible viewport regardless of UI scale.
	var viewport := get_viewport_rect()
	var center := viewport.get_center()
	playback.global_position = playback.get_canvas_transform().affine_inverse() * (
		center + Vector2(pan * viewport.size.x * 0.5, 0.0)
	)
	playback.max_distance = maxf(1.0, viewport.size.x)
	playback.play()
