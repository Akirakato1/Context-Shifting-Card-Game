extends RefCounted

const Solver := preload("res://src/core/scoring/guaranteed_hand_solver.gd")

var view: Dictionary = {}
var _key: Dictionary = {}
var _plan: Dictionary = {}
var _checkpoints: Array = []
var _submission_checkpoint: Dictionary = {}
var _status := ""
var _generation := 0
var _worker_generation := -1
var _thread: Thread
var _solver: GuaranteedHandSolver


func refresh(state: MatchState, player_id: StringName) -> bool:
	var player: PlayerState = state.players.get(player_id)
	if (
		player != null and player.active and not player.pending and not state.match_complete
		and state.phase == GameTypes.Phase.HAND_PLAY and (state.frozen or player.hand_locked)
	):
		# Reopening a locked hand or reconnecting can still use the last plan.
		return _set_view({})
	var key := _inputs(state, player)
	if key != _key:
		if not _reuse_plan(key):
			_generation += 1
			_status = "" if key.is_empty() else "calculating"
			_plan.clear()
			_checkpoints.clear()
			_submission_checkpoint.clear()
			if _solver != null:
				_solver.cancel()
		_key = key

	if _thread != null and not _thread.is_alive():
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		_solver = null
		if _worker_generation == _generation:
			_checkpoints = result.get("hand_checkpoints", [])
			_submission_checkpoint = result.get("submission_checkpoint", {})
			result.erase("hand_checkpoints")
			result.erase("submission_checkpoint")
			_plan = result
			_status = "ready" if not _plan.is_empty() else "unavailable"

	if _thread == null and _status == "calculating":
		_solver = Solver.capture(state, player_id)
		_worker_generation = _generation
		_thread = Thread.new()
		if _solver == null or _thread.start(_solver.solve_best_candidate.bind(true)) != OK:
			_thread = null
			_solver = null
			_status = "unavailable"

	if _status != "ready":
		return _set_view({} if _status.is_empty() else {"status": _status})
	var plan := _plan.duplicate()
	var pending := str(player.pending_manipulation.get("copy_id", &""))
	var plays: Array = plan.hand_play
	plan["pending_manipulation"] = pending
	plan["cancel_pending_manipulation"] = not pending.is_empty() and (
		plays.is_empty() or pending != str(plays[0].copy_id)
	)
	return _set_view({"status": "ready", "plan": plan})


func _set_view(next: Dictionary) -> bool:
	if view == next:
		return false
	view = next
	return true


func _reuse_plan(key: Dictionary) -> bool:
	if _status != "ready" or key.is_empty() or key.conditions != _key.conditions:
		return false
	var plays: Array = _plan.hand_play
	if plays.is_empty():
		return key.abilities == _key.abilities and (
			not _submission_checkpoint.is_empty() and key.hand == _submission_checkpoint
		)
	if plays.size() != _checkpoints.size():
		return false
	var abilities: Array = _key.abilities.duplicate()
	# Matching the complete hand and remaining inventory means the old optimum is still
	# reachable. A different target or a random play will fail this check.
	for index: int in plays.size():
		abilities.erase(plays[index].copy_id)
		if abilities == key.abilities and _checkpoints[index] == key.hand:
			_plan["hand_play"] = plays.slice(index + 1)
			_checkpoints = _checkpoints.slice(index + 1)
			return true
	return false


func close() -> void:
	if _thread != null:
		_solver.cancel()
		_thread.wait_to_finish()
	_thread = null
	_solver = null
	_key.clear()
	_plan.clear()
	_checkpoints.clear()
	_submission_checkpoint.clear()
	_status = ""
	view.clear()


func _inputs(state: MatchState, player: PlayerState) -> Dictionary:
	if (
		state.phase != GameTypes.Phase.HAND_PLAY or state.match_complete
		or player == null or not player.active or player.pending
	):
		return {}
	var abilities := player.ability_hand.map(func(ability: AbilityState): return ability.copy_id)
	abilities.sort()
	var fields := state.ability_deck.active_fields().map(func(field: FieldState): return field.ability.copy_id)
	var modifiers := player.factor_modifiers.map(func(modifier: ScoringTypes.FactorModifier):
		return [modifier.source_copy_id, modifier.factor_id, modifier.category_id,
			modifier.delta.numerator, modifier.delta.denominator]
	)
	var locked := player.submission_locked_card_ids.duplicate()
	locked.sort()
	return {
		"conditions": [state.round_number, state.active_context, state.context_direction,
			fields, modifiers, player.abilities_disabled, locked],
		"hand": Solver.hand_signature(player.hand),
		"abilities": abilities,
	}
