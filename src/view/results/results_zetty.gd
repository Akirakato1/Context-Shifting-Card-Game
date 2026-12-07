extends Control

@onready var _sprite: AnimatedSprite2D = $Sprite
@onready var _shadow: TextureRect = $Shadow
@onready var _bubble: PanelContainer = $Bubble

var _mouths: Dictionary
var _jump_clearance: PackedFloat32Array


func _ready() -> void:
	_mouths = {
		&"idle": _sprite.sprite_frames.get_meta(&"idle_mouth"),
		&"jump": _sprite.sprite_frames.get_meta(&"jump_mouth"),
	}
	_jump_clearance = _sprite.sprite_frames.get_meta(&"jump_clearance")
	$JumpButton.pressed.connect(_jump)
	_sprite.animation_finished.connect(_sprite.play.bind(&"idle"))
	_sprite.frame_changed.connect(_update_frame)
	_bubble.resized.connect(queue_redraw)


func present(show_hint: bool) -> void:
	visible = show_hint
	if show_hint and not _sprite.is_playing():
		_sprite.play(&"idle")
	elif not show_hint:
		_sprite.stop()


func _jump() -> void:
	_sprite.stop()
	_sprite.play(&"jump")


func _update_frame() -> void:
	var height := _jump_clearance[_sprite.frame] if _sprite.animation == &"jump" else 0.0
	_shadow.scale = Vector2.ONE.lerp(Vector2(0.67, 0.75), height)
	_shadow.modulate.a = lerpf(1.0, 0.50, height)
	queue_redraw()


func _draw() -> void:
	var style := _bubble.get_theme_stylebox("panel") as StyleBoxFlat
	var texture := _sprite.sprite_frames.get_frame_texture(_sprite.animation, _sprite.frame)
	var anchor: Vector2 = _mouths[_sprite.animation][_sprite.frame]
	var mouth := _sprite.position + (anchor - texture.get_size() * 0.5) * _sprite.scale
	var tail_y := clampf(mouth.y, _bubble.position.y + 22.0, _bubble.position.y + _bubble.size.y - 22.0)
	var tail_x := _bubble.position.x + 1.0
	var tail := PackedVector2Array([Vector2(tail_x, tail_y - 9.0), mouth, Vector2(tail_x, tail_y + 9.0)])
	draw_colored_polygon(tail, style.bg_color)
	draw_polyline(tail, style.border_color, 1.0, true)
