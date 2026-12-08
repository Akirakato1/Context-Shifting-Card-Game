extends RefCounted


static func can_watch(state: MatchState, player_id: StringName) -> bool:
	var player: PlayerState = state.players.get(player_id)
	return player != null and player.spectator and player.connected


static func view_id(id: Variant) -> String:
	return str(id).sha256_text().left(20)


static func is_current(state: MatchState, view: Dictionary) -> bool:
	return view.get("round_number") == state.round_number and view.get("phase") == state.phase


static func from_player(state: MatchState, player_id: StringName, payload: Dictionary) -> Dictionary:
	var player: PlayerState = state.players.get(player_id)
	if (
		player == null or not player.active or player.pending or player.spectator or not player.connected
		or not state.config.match_started or state.match_complete or not is_current(state, payload)
	):
		return {}
	var cards := {}
	for card in player.hand:
		cards[str(card.card_id)] = card
	var abilities := {}
	for ability in player.ability_hand:
		abilities[str(ability.copy_id)] = ability
	var focus: AbilityState
	var raw_focus: Variant = payload.get("focus", "")
	if raw_focus is String or raw_focus is StringName:
		focus = abilities.get(str(raw_focus))
	if focus != null and (player.abilities_disabled or not focus.definition.allows_phase(state.phase)):
		focus = null
	var sort: Variant = payload.get("sort_context", -1)
	var targeting: bool = focus != null and payload.get("targeting") == true
	var result := {
		"round_number": state.round_number, "phase": state.phase,
		"hand_order": _ids(payload.get("hand_order"), cards, 6),
		"flipped": _ids(payload.get("flipped"), cards, 6),
		"ability_order": _ids(payload.get("ability_order"), abilities, 5),
		"staged": selections(payload.get("staged"), cards) if state.phase == GameTypes.Phase.HAND_PLAY else [],
		"mimics": selections(payload.get("mimics"), cards),
		"sort_context": clampi(sort, -1, 2) if sort is int else -1,
		"rank_ascending": payload.get("rank_ascending", true) == true,
		"focus": view_id(focus.copy_id) if focus != null else "",
		"targeting": targeting,
	}
	if payload.get("tray_open") is bool:
		result["tray_open"] = payload.tray_open
	if targeting:
		var selection := _target_selection(state, player_id, focus, cards, payload.get("target_selection"))
		if not selection.is_empty():
			result["target_selection"] = selection
	return result


static func _target_selection(
	state: MatchState, player_id: StringName, ability: AbilityState, cards: Dictionary, selection: Variant
) -> Dictionary:
	if not selection is Dictionary or not selection.get("step") is int or not selection.get("choices") is Dictionary:
		return {}
	var index: int = selection.step
	var steps: Array = ability.definition.choice_schema.get("steps", [])
	if index < 0 or index >= steps.size():
		return {}
	var choices := {}
	for position in range(index + 1):
		var step: Dictionary = steps[position]
		var key := str(step.get("key", "step_%d" % position))
		var values: Variant = selection.choices.get(key)
		if not values is Array or values.is_empty():
			continue
		var count := clampi(int(step.get("count", step.get("max_count", 1))), 1, 6)
		var selected: Array = []
		match str(step.get("kind", "")):
			"card", "full_card":
				selected = _ids(values, cards, count)
			"half_card":
				for value in values.slice(0, count):
					if not value is Dictionary or not value.get("card_id") is String or not value.get("half_index") is int:
						continue
					var card: FullCardState = cards.get(value.card_id)
					var half: int = value.half_index
					if card == null or half not in [0, 1] or (step.get("ordinary_only", false) and card.half_at(half).is_joker()):
						continue
					var target := {"card_id": view_id(card.card_id), "half_index": half}
					if target not in selected:
						selected.append(target)
			"player":
				var sabotage := ability.definition.timing == AbilityDefinition.Timing.SABOTAGE
				for value in values.slice(0, count):
					if not value is String:
						continue
					var target: PlayerState = state.players.get(StringName(value))
					if target == null or not target.active or target.pending or target.spectator:
						continue
					if not sabotage or (target.player_id != player_id and target.connected):
						selected.append(value)
			"half_index", "suit":
				for value in values.slice(0, count):
					if value is int and value in step.get("eligible", []):
						selected.append(value)
		if not selected.is_empty():
			choices[key] = selected
	return {"step": index, "choices": choices}


static func selections(entries: Variant, cards: Dictionary) -> Array:
	var result: Array = []
	if not entries is Array:
		return result
	var seen := {}
	for entry in entries.slice(0, 6):
		if not entry is Dictionary or not entry.get("half_index") is int:
			continue
		var original: Variant = entry.get("card_id")
		if not (original is String or original is StringName):
			continue
		var id := str(original)
		var card: FullCardState = cards.get(id)
		if card == null or seen.has(id) or int(entry.half_index) not in [0, 1]:
			continue
		seen[id] = true
		var mimics: Array = []
		var choices: Variant = entry.get("joker_choices")
		if choices is Array:
			for choice in choices.slice(0, 2):
				if not choice is Dictionary:
					continue
				var half: Variant = choice.get("half_index")
				var context: Variant = choice.get("context")
				var suit: Variant = choice.get("suit")
				var rank: Variant = choice.get("rank", 0)
				if (
					half is int and half in [0, 1] and card.half_at(half).is_joker()
					and HalfCardState.joker_choice_error(context, suit, rank).is_empty()
				):
					mimics.append({"half_index": half, "context": context, "suit": suit, "rank": rank})
		result.append({"view_id": view_id(id), "half_index": entry.half_index, "mimics": mimics})
	return result


static func _ids(values: Variant, allowed: Dictionary, maximum: int) -> Array:
	var result: Array = []
	if values is Array:
		for value in values.slice(0, maximum):
			if (value is String or value is StringName) and allowed.has(str(value)):
				var alias := view_id(value)
				if alias not in result:
					result.append(alias)
	return result


static func action_payload(source: Dictionary) -> Dictionary:
	var result := {}
	for key in ["ability_id", "source_player_id", "target_player_id", "success",
		"changed", "locked", "no_eligible_half", "draw_context_counts"]:
		if source.has(key):
			result[key] = source[key]
	for key in ["replacement_card_ids", "card_ids"]:
		if source.has(key):
			result[key] = source[key].map(view_id)
	if source.has("card_changes"):
		var changes: Array = []
		for entry: Dictionary in source.card_changes:
			var change := {"before": entry.get("before", {}), "after": entry.get("after", {})}
			if entry.has("card_id"):
				change["card_id"] = view_id(entry.card_id)
			if entry.has("half_index"):
				change["half_index"] = entry.half_index
			changes.append(change)
		result["card_changes"] = changes
	return result
