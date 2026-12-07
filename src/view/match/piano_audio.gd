extends Node

const GameTypes := preload("res://src/core/common/game_types.gd")
const Preferences := preload("res://src/view/app/gameplay_preferences.gd")
const ROOT_SPACING := 3
const NOTE_VOLUME_DB := -11.0
const RELEASE_SECONDS := 0.30

const SAMPLES := [
	preload("res://assets/sound_effects/piano/c3.wav"),
	preload("res://assets/sound_effects/piano/ds3.wav"),
	preload("res://assets/sound_effects/piano/fs3.wav"),
	preload("res://assets/sound_effects/piano/a3.wav"),
	preload("res://assets/sound_effects/piano/c4.wav"),
	preload("res://assets/sound_effects/piano/ds4.wav"),
	preload("res://assets/sound_effects/piano/fs4.wav"),
	preload("res://assets/sound_effects/piano/a4.wav"),
	preload("res://assets/sound_effects/piano/c5.wav"),
]

var _held: Dictionary[StringName, Dictionary] = {}


func press(player_id: StringName, note: int) -> void:
	if player_id.is_empty() or note < GameTypes.PIANO_NOTE_MIN or note > GameTypes.PIANO_NOTE_MAX:
		return
	var previous: Dictionary = _held.get(player_id, {})
	if not previous.is_empty():
		if previous.note == note:
			return
		release(player_id, previous.note)
	var offset := note - GameTypes.PIANO_NOTE_MIN
	var sample_index := roundi(float(offset) / ROOT_SPACING)
	var player := AudioStreamPlayer.new()
	player.stream = SAMPLES[sample_index]
	player.volume_db = NOTE_VOLUME_DB
	player.bus = Preferences.WIDGETS
	player.pitch_scale = pow(2.0, (offset - sample_index * ROOT_SPACING) / 12.0)
	add_child(player)
	_held[player_id] = {"note": note, "player": player}
	player.play()


func release(player_id: StringName, note: int) -> void:
	var held: Dictionary = _held.get(player_id, {})
	if held.is_empty() or held.note != note:
		return
	_held.erase(player_id)
	var player: AudioStreamPlayer = held.player
	var fade := player.create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	fade.tween_property(player, "volume_db", -60.0, RELEASE_SECONDS)
	fade.tween_callback(player.queue_free)


func stop_all() -> void:
	_held.clear()
	for player: AudioStreamPlayer in get_children():
		player.stop()
		player.queue_free()
