extends Node

const GameplayPreferences = preload("res://src/view/app/gameplay_preferences.gd")
const PACK := "res://assets/sound_effects/Tabletop Games SFX Pack/JDSherbert - Tabletop Games SFX Pack - "
const CARD_PACK := "res://assets/sound_effects/Card Game SFX Lite (Free)/wav/oneshots/"
const TABLE_LOOP := "res://assets/sound_effects/Card Game SFX Lite (Free)/wav/loops/card_table_quiet_loop_01.wav"
const CUES := {
	&"hover": [CARD_PACK + "card_hover_01.wav", -21.0, 1.0, 0.0],
	&"select": [CARD_PACK + "card_select_01.wav", -17.0, 1.0, 0.0],
	&"flip": [CARD_PACK + "card_flip_01.wav", -15.0, 1.0, 0.0],
	&"shuffle": [CARD_PACK + "card_shuffle_overhand_01.wav", -11.0, 1.0, 0.0],
	&"drag": [CARD_PACK + "card_slide_01.wav", -17.0, 1.0, 0.0],
	&"drop": [CARD_PACK + "card_place_01.wav", -19.0, 1.0, 0.0],
	&"draw": [CARD_PACK + "card_draw_01.wav", -21.0, 1.0, 0.0],
	&"deal": [CARD_PACK + "card_deal_01.wav", -21.0, 1.0, 0.0],
	&"reveal": [CARD_PACK + "card_foil_shine_01.wav", -22.0, 1.0, 0.0],
	&"score": [CARD_PACK + "score_tick_01.wav", -22.0, 1.0, 0.0],
	&"score_milestone": [CARD_PACK + "dice_shake_01.wav", -17.0, 1.15, 0.0],
	&"score_multiplier": [CARD_PACK + "mult_up_01.wav", -20.0, 1.0, 0.0],
	&"clock_tick": [CARD_PACK + "deck_tap_01.wav", -18.0, 1.18, 0.0],
	&"clock_reverse": [PACK + "Piece Move - 2.wav", -17.0, 0.92, 0.0],
	&"phase_sign_land": [PACK + "Piece Impact - 1.wav", -19.0, 0.82, 0.0],
	&"phase_chain_drop": ["res://assets/sound_effects/phase_chain_drop.wav", -15.0, 1.0, 0.0],
	&"phase_chain_pull": ["res://assets/sound_effects/phase_chain_pull.wav", -15.0, 1.0, 0.0],
	&"match_countdown": ["res://assets/sound_effects/match_countdown.wav", -13.0, 1.0, 0.0],
	&"invalid": ["res://assets/sound_effects/invalid_action.wav", -16.0, 1.0, 0.0],
	&"round_win": [CARD_PACK + "hand_win_01.wav", -15.0, 1.0, 0.0],
	&"round_loss": [CARD_PACK + "hand_lose_01.wav", -19.0, 1.0, 0.0],
	&"prime": [PACK + "Deck Deal - 2.wav", -11.0, 1.36, 0.010],
	&"unprime": [PACK + "Dice Pickup - 2.wav", -16.0, 0.95, 0.045],
	&"play": [PACK + "Piece Impact - 2.wav", -10.0, 0.92, 0.041],
}
const PACK_FALLBACKS := {
	&"clock_reverse": CARD_PACK + "card_flip_01.wav",
	&"phase_sign_land": CARD_PACK + "deck_tap_01.wav",
	&"prime": CARD_PACK + "card_deal_01.wav",
	&"unprime": CARD_PACK + "dice_shake_01.wav",
	&"play": CARD_PACK + "card_place_01.wav",
}
const CLOWN_HORN := preload("res://assets/sound_effects/clown_horn.wav")
const CLOWN_SQUEAK := preload("res://assets/sound_effects/clown_squeak.wav")
const CLOWN_WHISTLE := preload("res://assets/sound_effects/clown_whistle.wav")
const CLOWN_CUES := {
	&"hover": [CLOWN_SQUEAK, -23.0, 1.42],
	&"select": [CLOWN_SQUEAK, -16.0, 1.05],
	&"flip": [CLOWN_WHISTLE, -16.0, 1.46],
	&"shuffle": [CLOWN_WHISTLE, -17.0, 1.12],
	&"drag": [CLOWN_SQUEAK, -18.0, 0.81],
	&"drop": [CLOWN_HORN, -21.0, 1.50],
	&"invalid": [CLOWN_HORN, -20.0, 1.25],
	&"prime": [CLOWN_WHISTLE, -14.0, 1.27],
	&"unprime": [CLOWN_SQUEAK, -18.0, 0.65],
	&"play": [CLOWN_HORN, -13.0, 1.0],
	&"target": [CLOWN_SQUEAK, -14.0, 1.24],
}
const HOVER_COOLDOWN_MSEC := 95

var clown_mode := false
var _players: Dictionary[StringName, AudioStreamPlayer] = {}
var _clown_players: Dictionary[StringName, AudioStreamPlayer] = {}
var _mouse_motion_id := 0
var _last_hover_motion := -1
var _last_hover_msec := -HOVER_COOLDOWN_MSEC


func _ready() -> void:
	for cue in CUES:
		var settings: Array = CUES[cue]
		var path: String = settings[0]
		if not ResourceLoader.exists(path):
			path = PACK_FALLBACKS.get(cue, "")
		if not path.is_empty() and ResourceLoader.exists(path):
			_players[cue] = _add_player(str(cue), load(path) as AudioStream, settings[1], settings[2])
	for cue: StringName in CLOWN_CUES:
		var settings: Array = CLOWN_CUES[cue]
		_clown_players[cue] = _add_player("Clown_" + str(cue), settings[0], settings[1], settings[2])
	for cue in [&"draw", &"deal"]:
		if _players.has(cue):
			_players[cue].max_polyphony = 2
	_start_ambience()


func _start_ambience() -> void:
	if not ResourceLoader.exists(TABLE_LOOP):
		return
	var source := load(TABLE_LOOP) as AudioStreamWAV
	if source == null:
		return
	var stream := source.duplicate() as AudioStreamWAV
	stream.loop_begin = 0
	stream.loop_end = roundi(stream.get_length() * stream.mix_rate)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	var ambient := AudioStreamPlayer.new()
	ambient.name = "Ambient"
	ambient.stream = stream
	ambient.volume_db = -45.0
	ambient.bus = GameplayPreferences.AMBIENT
	add_child(ambient)
	ambient.play()
	create_tween().tween_property(ambient, "volume_db", -12.0, 0.65)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and not event.relative.is_zero_approx():
		_mouse_motion_id += 1


func play(cue: StringName) -> void:
	var regular_cue := &"select" if cue == &"target" else cue
	var clown_player: AudioStreamPlayer = _clown_players.get(cue) if clown_mode else null
	var player: AudioStreamPlayer = clown_player if clown_player != null else _players.get(regular_cue)
	if player == null:
		return
	if cue == &"hover":
		# A snapshot can replace the card under a stationary cursor.
		var now := Time.get_ticks_msec()
		if _last_hover_motion == _mouse_motion_id or now - _last_hover_msec < HOVER_COOLDOWN_MSEC:
			return
		_last_hover_msec = now
		_last_hover_motion = _mouse_motion_id
	player.play(0.0 if clown_player != null else float(CUES[regular_cue][3]))


func _add_player(node_name: String, stream: AudioStream, volume_db: float, pitch: float) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = node_name
	player.stream = stream
	player.volume_db = volume_db
	player.pitch_scale = pitch
	player.bus = GameplayPreferences.SOUND_EFFECTS
	add_child(player)
	return player
