extends RefCounted

const GameTypes := preload("res://src/core/common/game_types.gd")
const ScoringReference := preload("res://src/view/app/scoring_reference.gd")
const CUES := ["factor_modifier_applied", "field_played", "sabotage_resolved", "manipulation_resolved"]

var state: Dictionary = {}
var pen_layers: Dictionary = {}
var positions: Dictionary = {}
var index := -1
var _timeline: Array = []
var _layouts: Dictionary = {}
var _catalog: Dictionary = {}


func load_record(record: Dictionary) -> void:
	_timeline = record.get("timeline", [])
	positions.clear()
	_catalog.clear()
	for step: int in _timeline.size():
		if _timeline[step][1] != "state":
			continue
		var delta: Dictionary = _timeline[step][2].get("delta", {})
		var round_number := int(delta.get("round_number", 0))
		if round_number > 0 and not positions.has(round_number):
			positions[round_number] = step
	seek(0)


func seek(step: int) -> void:
	index = -1
	state.clear()
	_layouts.clear()
	pen_layers.clear()
	for position: int in range(mini(step + 1, _timeline.size())):
		apply_next()


func apply_next() -> Array:
	if index + 1 >= _timeline.size():
		return []
	index += 1
	var entry: Array = _timeline[index]
	var payload: Dictionary = entry[2]
	match String(entry[1]):
		"state":
			var previous_round: Variant = state.get("round_number")
			var previous_phase: Variant = state.get("phase")
			for key: Variant in payload.get("removed", []):
				state.erase(key)
			state.merge(payload.get("delta", {}), true)
			if state.get("round_number") != previous_round or state.get("phase") != previous_phase:
				_clear_phase_layouts()
			if _catalog.is_empty() and state.get("lobby_settings") is Dictionary:
				_catalog = ScoringReference.catalog_from_config(state.lobby_settings)
			state["scoring_catalog"] = _catalog
			state["recording"] = true
			state["local_role"] = "spectator"
		"view":
			_layouts[payload.player_id] = payload.layout
		"pen":
			if str(payload.get("ink", "")).is_empty():
				pen_layers.erase(str(payload.get("player_id", "")))
			else:
				pen_layers[str(payload.get("player_id", ""))] = payload
	return entry


func _clear_phase_layouts() -> void:
	for player_id: String in _layouts.keys():
		var previous: Dictionary = _layouts[player_id]
		if previous.has("tray_open"):
			_layouts[player_id] = {
				"tray_open": previous.tray_open, "revision": previous.get("revision", -1),
				"round_number": state.get("round_number"), "phase": state.get("phase"),
			}
		else:
			_layouts.erase(player_id)


func model(preferred_id: String) -> Dictionary:
	var snapshot := state.duplicate()
	snapshot["spectator_views"] = _layouts.duplicate()
	snapshot["replay_preferred_player_id"] = preferred_id
	return snapshot


func end_of_round(round_number: int) -> int:
	return int(positions.get(round_number + 1, _timeline.size())) - 1


func at_end() -> bool:
	return index >= _timeline.size() - 1


func next_delay() -> float:
	var milliseconds := 700
	if not at_end():
		milliseconds = clampi(_timeline[index + 1][0], 80, 1_500)
	if index < 0:
		return milliseconds / 1000.0
	var entry: Array = _timeline[index]
	if entry[1] == "state":
		var payload: Dictionary = entry[2]
		var cues := 0
		for event: Dictionary in payload.get("events", []):
			if event.get("kind") in CUES:
				cues += 1
		milliseconds = maxi(milliseconds, cues * 2_100)
		var entered_phase: Variant = payload.get("delta", {}).get("phase")
		if entered_phase == GameTypes.Phase.MAIN_2:
			milliseconds = maxi(milliseconds, _reveal_duration_msec())
		elif entered_phase == GameTypes.Phase.END:
			milliseconds = maxi(milliseconds, 900)
	elif entry[1] == "view":
		var layout: Dictionary = entry[2].get("layout", {})
		var ability_step := bool(layout.get("targeting", false)) or not str(layout.get("focus", "")).is_empty()
		milliseconds = maxi(milliseconds, 280 if ability_step else 130)
	return milliseconds / 1000.0


func _reveal_duration_msec() -> int:
	var duration := 0
	for player: Dictionary in state.get("players", []):
		if not player.has("revealed_submission"):
			continue
		duration += (GameTypes.MAIN_2_PASS_REVIEW_MSEC if player.revealed_submission.get("cards", []).is_empty()
			else GameTypes.MAIN_2_REVIEW_MSEC_PER_PLAYER)
	return duration
