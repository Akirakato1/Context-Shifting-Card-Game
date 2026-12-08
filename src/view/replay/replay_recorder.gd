extends RefCounted

const Library := preload("res://src/view/replay/replay_library.gd")
const GameTypes := preload("res://src/core/common/game_types.gd")
const MAX_ENTRIES := 60_000

var _entries: Array = []
var _last_state: Dictionary = {}
var _views: Dictionary = {}
var _last_msec := 0
var _view_revision := 0
var _created := 0.0
var _overflow := false
var _bytes := 0


func reset() -> void:
	_entries.clear()
	_last_state.clear()
	_views.clear()
	_view_revision = 0
	_overflow = false
	_bytes = 0


func record_state(snapshot: Dictionary, events: Array, now_msec: int) -> void:
	if _overflow:
		return
	if _entries.is_empty():
		_created = Time.get_unix_time_from_system()
		_last_msec = now_msec
	if snapshot.phase != _last_state.get("phase") or snapshot.round_number != _last_state.get("round_number"):
		_views.clear()
	var delta := {}
	for key: Variant in snapshot:
		if key not in _last_state or snapshot[key] != _last_state[key]:
			delta[key] = snapshot[key]
	var removed: Array = []
	for key: Variant in _last_state:
		if key not in snapshot:
			removed.append(key)
	if not delta.is_empty() or not events.is_empty() or not removed.is_empty():
		_append("state", {"delta": delta, "events": events, "removed": removed}, now_msec)
		_last_state = snapshot


func record_view(player_id: String, view: Dictionary, now_msec: int) -> void:
	if _entries.is_empty() or view.is_empty():
		return
	var layout := view.duplicate(true)
	layout.erase("revision")
	if _views.get(player_id) == layout:
		return
	_views[player_id] = layout.duplicate(true)
	_view_revision += 1
	layout["revision"] = _view_revision
	_append("view", {"player_id": player_id, "layout": layout}, now_msec)


func record_widget(kind: String, event: Dictionary, now_msec: int) -> void:
	if not _entries.is_empty():
		_append(kind, event.duplicate(true), now_msec)


func finish(player_id: String) -> Dictionary:
	if _entries.is_empty() or _overflow or not bool(_last_state.get("match_complete", false)):
		return {}
	var names := PackedStringArray()
	var winner := ""
	for player: Dictionary in _last_state.get("players", []):
		if player.get("spectator", false) or player.get("pending", false):
			continue
		names.append(str(player.get("name", "Player")))
		if player.get("player_id") == _last_state.get("winner_id"):
			winner = str(player.get("name", ""))
	return {
		"version": 1,
		"header": {
			"id": Library.new_id(), "created": _created, "title": " · ".join(names),
			"rounds": int(_last_state.get("round_number", 1)), "winner": winner,
			"host_player_id": player_id, "practice": bool(_last_state.get("is_practice", false)),
		},
		"timeline": _entries.duplicate(),
	}


func _append(kind: String, payload: Dictionary, now_msec: int) -> void:
	if _overflow:
		return
	var entry := [maxi(now_msec - _last_msec, 0), kind, payload]
	_bytes += var_to_bytes(entry).size()
	if _entries.size() >= MAX_ENTRIES or _bytes > Library.MAX_EXPANDED_BYTES - 65_536:
		reset()
		_overflow = true
		return
	_entries.append(entry)
	_last_msec = now_msec
