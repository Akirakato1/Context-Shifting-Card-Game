extends RefCounted

const ButtonArt := preload("res://src/view/match/match_button_art.gd")
const Preferences := preload("res://src/view/app/gameplay_preferences.gd")
const CARD_SFX := "res://assets/sound_effects/Card Game SFX Lite (Free)/wav/oneshots/"
const FALLBACK_SOUND := preload("res://assets/sound_effects/match_countdown.wav")


static func skin(button: Button, texture: Texture2D) -> void:
	ButtonArt.skin(button, texture)
	bind(button)


static func bind(button: Button) -> void:
	if button.has_meta(&"menu_button_feedback"):
		return
	button.set_meta(&"menu_button_feedback", true)
	if button.mouse_default_cursor_shape == Control.CURSOR_ARROW:
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var resting_tint := button.self_modulate
	button.mouse_entered.connect(func(): _play(button, &"Hover"))
	button.button_down.connect(func():
		if not button.disabled:
			button.self_modulate = resting_tint.darkened(0.42)
			_play(button, &"Click")
	)
	button.button_up.connect(func(): button.self_modulate = resting_tint)
	button.visibility_changed.connect(func():
		if not button.is_visible_in_tree():
			button.self_modulate = resting_tint
	)


static func _play(button: Button, cue: StringName) -> void:
	if button.disabled or not button.is_visible_in_tree():
		return
	# The screen can be replaced by the same click that starts the sound.
	var root := button.get_tree().root
	var sounds := root.get_node_or_null(^"MenuButtonSounds")
	if sounds == null:
		sounds = Node.new()
		sounds.name = "MenuButtonSounds"
		root.add_child(sounds)
	var player := sounds.get_node_or_null(NodePath(String(cue))) as AudioStreamPlayer
	if player == null:
		var hover := cue == &"Hover"
		var path := CARD_SFX + ("card_hover_01.wav" if hover else "card_select_01.wav")
		player = AudioStreamPlayer.new()
		player.name = cue
		player.bus = Preferences.SOUND_EFFECTS
		player.volume_db = -21.0 if hover else -17.0
		if ResourceLoader.exists(path):
			player.stream = load(path) as AudioStream
		else:
			player.stream = FALLBACK_SOUND
			player.pitch_scale = 1.65 if hover else 0.85
			player.volume_db -= 6.0
		sounds.add_child(player)
	player.play()
