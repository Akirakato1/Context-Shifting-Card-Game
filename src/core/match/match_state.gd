class_name MatchState
extends RefCounted

const GameTypes = preload("res://src/core/common/game_types.gd")
const RandomSource = preload("res://src/core/common/random_source.gd")
const HalfCardState = preload("res://src/core/cards/half_card_state.gd")
const FullCardState = preload("res://src/core/cards/full_card_state.gd")
const ContextPile = preload("res://src/core/cards/context_pile.gd")
const CardFactory = preload("res://src/core/cards/card_factory.gd")
const AbilityDefinition = preload("res://src/core/abilities/ability_definition.gd")
const AbilityState = preload("res://src/core/abilities/ability_state.gd")
const AbilityDeckState = preload("res://src/core/abilities/ability_deck_state.gd")
const FieldEffectResolver = preload("res://src/core/abilities/field_effect_resolver.gd")
const MatchConfig = preload("res://src/core/match/match_config.gd")
const PlayerState = preload("res://src/core/match/player_state.gd")
const Rational = preload("res://src/core/common/rational.gd")
const ScoringTypes = preload("res://src/core/scoring/scoring_types.gd")

const MAX_CONTEXT_RANK := 10
const CONTEXT_CARD_COPIES := 3
const CONTEXT_SUIT_COUNT := GameTypes.Suit.SEA - GameTypes.Suit.MOUNTAIN + 1
const CONTEXT_PILE_CAPACITY := MAX_CONTEXT_RANK * CONTEXT_SUIT_COUNT * CONTEXT_CARD_COPIES + 1

var config: MatchConfig
var seed: int
var rng: RandomSource
var piles: Dictionary = {}
var ability_deck: AbilityDeckState
var players: Dictionary = {}
var seat_order: Array[StringName] = []
var round_number := 1
var active_context := GameTypes.Context.RISE
var context_direction := GameTypes.ContextDirection.FORWARD
var phase := GameTypes.Phase.START
var winner_id: StringName = &""
var end_reason := ""
var match_complete := false
var start_ability_drawn_round := 0
var start_prepared_round := 0
var phase_started_msec := -1
var phase_deadline_msec := -1
var reaction_deadline_msec := -1
var last_round_winner_id: StringName = &""
var host_player_id: StringName = &""
var frozen := false
var freeze_started_msec := -1
var next_full_card_sequence := 1
var accepted_command_ids: Dictionary = {}
var start_requests: Dictionary = {}
var public_history: Array[Dictionary] = []

const PUBLIC_HISTORY_LIMIT := 32


static func create(match_config: MatchConfig, match_seed: int, allow_single_player: bool = false) -> MatchState:
	var config_error := match_config.validate(allow_single_player)
	assert(config_error.is_empty(), "invalid match config: %s" % config_error)
	var state := _new_state()
	state.config = match_config
	state.seed = match_seed
	state.rng = RandomSource.new(match_seed)
	state.piles = state._build_piles()
	state.ability_deck = state._build_ability_deck()
	state.seat_order = match_config.active_player_ids
	state.host_player_id = state.seat_order[0]
	for index in range(state.seat_order.size()):
		var player_id := state.seat_order[index]
		var player := PlayerState.new(player_id, index)
		player.hand = CardFactory.build_opening_hand(
			state.piles, state.rng, state.allocate_card_id, state.active_context
		)
		player.ability_hand = state.ability_deck.draw(
			player_id, state.ability_deck.starting_hand_size, state.rng
		)
		state.players[player_id] = player
		state.accepted_command_ids[player_id] = {}
	for spectator_id in match_config.spectator_ids:
		state.players[spectator_id] = PlayerState.new(spectator_id, -1, true)
		state.accepted_command_ids[spectator_id] = {}
	match_config.lock_for_match()
	return state


func replace_lobby_ability_deck(definitions: Array[AbilityDefinition]) -> StringName:
	if phase != GameTypes.Phase.START or match_complete:
		return &"config_locked"
	var error := config.set_ability_definitions(definitions)
	if not error.is_empty():
		return error
	ability_deck = _build_ability_deck()
	for player_id in seat_order:
		var player: PlayerState = players[player_id]
		player.ability_hand.clear()
		if player.active and not player.pending:
			player.ability_hand = ability_deck.draw(player_id, ability_deck.starting_hand_size, rng)
	return &""


func _build_ability_deck() -> AbilityDeckState:
	var cards: Array[AbilityState] = []
	var definitions := config.ability_definitions
	for index in range(definitions.size()):
		cards.append(AbilityState.new(StringName("ability-copy-%03d" % index), definitions[index]))
	return AbilityDeckState.new(rng.shuffle(cards))


func deal_start_abilities() -> Dictionary:
	var drawn_by_player := {}
	if start_ability_drawn_round == round_number:
		return drawn_by_player
	start_ability_drawn_round = round_number
	if round_number == 1:
		return drawn_by_player
	var hand_limit := ability_deck.end_hand_limit + ability_deck.start_draw_count
	for player_id in seat_order:
		var player: PlayerState = players[player_id]
		if not player.active or player.pending:
			continue
		var count := clampi(hand_limit - player.ability_hand.size(), 0, ability_deck.start_draw_count)
		var drawn := ability_deck.draw(player_id, count, rng)
		player.ability_hand.append_array(drawn)
		drawn_by_player[player_id] = drawn
	return drawn_by_player


func refresh_joker_defaults() -> void:
	var contexts := FieldEffectResolver.active_contexts(active_context, ability_deck.active_fields())
	for player_id in seat_order:
		var player: PlayerState = players[player_id]
		if not player.active or player.pending:
			continue
		for card: FullCardState in player.hand:
			card.first.refresh_joker_default(active_context, contexts)
			card.second.refresh_joker_default(active_context, contexts)


func resolve_round(final_scores: Dictionary) -> StringName:
	var highest := -1
	var lowest := -1
	var leaders: Array[StringName] = []
	for player_id in seat_order:
		var player: PlayerState = players[player_id]
		if not player.active or player.pending: continue
		var score: int = final_scores.get(player_id, 0)
		lowest = score if lowest < 0 else mini(lowest, score)
		if score > highest:
			highest = score
			leaders = [player_id]
		elif score == highest:
			leaders.append(player_id)
	if leaders.size() != 1:
		return &""
	var round_winner_id := leaders[0]
	var round_winner: PlayerState = players[round_winner_id]
	if config.victory_mode == GameTypes.VictoryMode.SCORE_RACE:
		round_winner.match_score += highest - lowest
		if round_winner.match_score >= config.victory_target:
			_set_winner(round_winner_id)
	else:
		round_winner.round_wins += 1
		if round_winner.round_wins >= config.victory_target:
			_set_winner(round_winner_id)
	return round_winner_id


func remove_active_player(player_id: StringName) -> void:
	if not players.has(player_id): return
	var player: PlayerState = players[player_id]
	if not player.active: return
	player.active = false
	player.ready = false
	player.match_score = 0
	player.round_wins = 0
	var remaining := active_player_ids().filter(func(id): return not players[id].pending)
	if remaining.size() == 1:
		_set_winner(remaining[0], "last_player_standing")


func active_player_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for player_id in seat_order:
		if players[player_id].active:
			result.append(player_id)
	return result


func ordered_player_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	result.assign(seat_order)
	var non_seated: Array[StringName] = []
	for player_id_variant in players:
		var player_id: StringName = player_id_variant
		if not result.has(player_id):
			non_seated.append(player_id)
	non_seated.sort_custom(func(first: StringName, second: StringName):
		return str(first) < str(second)
	)
	result.append_array(non_seated)
	return result


func allocate_card_id() -> StringName:
	var result := StringName("card-%08d" % next_full_card_sequence)
	next_full_card_sequence += 1
	return result


func record_public_events(events: Array) -> void:
	for event in events:
		if event == null or event.audience != &"public":
			continue
		public_history.append({
			"kind": str(event.kind),
			"payload": event.payload.duplicate(true),
			"round_number": round_number,
			"phase": phase,
		})
	while public_history.size() > PUBLIC_HISTORY_LIMIT:
		public_history.pop_front()


func to_dict() -> Dictionary:
	var player_ids := ordered_player_ids()
	var serialized_players: Array = []
	for player_id in player_ids:
		var player: PlayerState = players[player_id]
		var serialized_hand: Array = []
		for card in player.hand: serialized_hand.append(_serialize_full_card(card))
		var ability_ids: Array = []
		for ability in player.ability_hand: ability_ids.append(str(ability.copy_id))
		var modifiers: Array = []
		for modifier in player.factor_modifiers:
			modifiers.append({
				"factor_id": str(modifier.factor_id), "category_id": str(modifier.category_id),
				"numerator": modifier.delta.numerator, "denominator": modifier.delta.denominator,
				"source_copy_id": str(modifier.source_copy_id),
				"source_definition_id": str(modifier.source_definition_id),
			})
		var completed_manipulations: Array = []
		for ability_id in player.completed_manipulation_ids:
			completed_manipulations.append(str(ability_id))
		var submission_locks: Array = []
		for card_id in player.submission_locked_card_ids:
			submission_locks.append(str(card_id))
		var submitted_faces: Array = []
		for face in player.submitted_faces:
			submitted_faces.append(_serialize_face(face))
		serialized_players.append({
			"player_id": str(player.player_id), "seat_index": player.seat_index,
			"avatar_id": player.avatar_id, "zetty_enabled": player.zetty_enabled,
			"spectator": player.spectator, "active": player.active, "pending": player.pending,
			"connected": player.connected, "ready": player.ready, "hand": serialized_hand,
			"ability_hand": ability_ids, "match_score": player.match_score,
			"abilities_disabled": player.abilities_disabled,
			"round_wins": player.round_wins, "replenishment_needed": player.replenishment_needed,
			"factor_modifiers": modifiers,
			"pending_manipulation": player.pending_manipulation.duplicate(true),
			"staged_submission": player.staged_submission.duplicate(true),
			"has_staged_submission": player.has_staged_submission,
			"deadline_submission": player.deadline_submission.duplicate(true) if player.deadline_submission is Array else null,
			"hand_locked": player.hand_locked,
			"submitted_card_ids": player.submitted_cards.map(func(card: FullCardState): return str(card.card_id)),
			"submitted_faces": submitted_faces,
			"submitted_card_views": player.submitted_card_views.duplicate(true),
			"submission_revealed": player.submission_revealed,
			"locked_normal": _serialize_normal_result(player.locked_normal),
			"locked_context": _serialize_context_result(player.locked_context),
			"provisional_score": _serialize_score_breakdown(player.provisional_score),
			"completed_manipulation_ids": completed_manipulations,
			"submission_locked_card_ids": submission_locks,
			"finalized_score": player.finalized_score,
			"end_discard_complete": player.end_discard_complete,
			"end_discard_copy_ids": player.end_discard_copy_ids.map(func(id: StringName): return str(id)),
			"activation_round": player.activation_round,
			"disconnect_deadline_msec": player.disconnect_deadline_msec,
			"reconnect_token": player.reconnect_token,
		})
	var serialized_piles := {}
	for context in piles:
		var pile: ContextPile = piles[context]
		serialized_piles[str(context)] = {
			"draw": _serialize_halves(pile.snapshot_draw_cards()),
			"used": _serialize_halves(pile.snapshot_used_cards()),
		}
	var seats: Array = []
	for id in seat_order: seats.append(str(id))
	var serialized_accepted := {}
	for player_id in accepted_command_ids:
		var command_ids: Array = []
		for command_id in accepted_command_ids[player_id]:
			command_ids.append(str(command_id))
		command_ids.sort()
		serialized_accepted[str(player_id)] = command_ids
	var serialized_requests := {}
	for player_id in start_requests:
		var request := {}
		for context in start_requests[player_id]:
			request[str(context)] = start_requests[player_id][context]
		serialized_requests[str(player_id)] = request
	return {
		"config": config.to_dict(), "seed": seed, "rng_state": rng.state_token(),
		"piles": serialized_piles, "ability_deck": ability_deck.to_dict(),
		"players": serialized_players, "seat_order": seats, "round_number": round_number,
		"active_context": active_context, "context_direction": context_direction, "phase": phase,
		"winner_id": str(winner_id), "end_reason": end_reason, "match_complete": match_complete,
		"start_ability_drawn_round": start_ability_drawn_round,
		"start_prepared_round": start_prepared_round,
		"phase_started_msec": phase_started_msec, "phase_deadline_msec": phase_deadline_msec,
		"reaction_deadline_msec": reaction_deadline_msec,
		"last_round_winner_id": str(last_round_winner_id),
		"host_player_id": str(host_player_id), "frozen": frozen,
		"freeze_started_msec": freeze_started_msec,
		"next_full_card_sequence": next_full_card_sequence,
		"accepted_command_ids": serialized_accepted,
		"start_requests": serialized_requests,
		"public_history": public_history.duplicate(true),
	}


static func from_dict(data: Dictionary) -> MatchState:
	var state := _new_state()
	state.config = MatchConfig.from_dict(data.config)
	state.seed = data.seed
	state.rng = RandomSource.new(state.seed)
	state.rng.restore_state_token(data.rng_state)
	state.active_context = data.active_context
	for context_key: String in data.piles:
		var context := int(context_key)
		var pile_data: Dictionary = data.piles[context_key]
		var draw_cards := state._deserialize_halves(pile_data.draw)
		var pile := ContextPile.new(context, draw_cards)
		for used in state._deserialize_halves(pile_data.used): pile.discard(used)
		state.piles[context] = pile
	state.ability_deck = AbilityDeckState.new([])
	state.ability_deck.load_dict(data.ability_deck)
	for id: String in data.seat_order: state.seat_order.append(StringName(id))
	for player_data: Dictionary in data.players:
		var player := PlayerState.new(
			StringName(player_data.player_id), player_data.seat_index, player_data.spectator
		)
		player.active = player_data.active
		player.pending = player_data.pending
		player.connected = player_data.connected
		player.ready = player_data.ready
		for card_data: Dictionary in player_data.hand:
			var card := state._deserialize_full_card(card_data)
			card.initialize_joker_contexts(state.active_context)
			player.hand.append(card)
		for copy_id: String in player_data.ability_hand:
			player.ability_hand.append(state.ability_deck.card_by_id(StringName(copy_id)))
		player.match_score = player_data.match_score
		player.round_wins = player_data.round_wins
		player.replenishment_needed = player_data.replenishment_needed
		for modifier_data: Dictionary in player_data.get("factor_modifiers", []):
			player.factor_modifiers.append(ScoringTypes.FactorModifier.new(
				StringName(modifier_data.factor_id), StringName(modifier_data.category_id),
				Rational.new(modifier_data.numerator, modifier_data.denominator),
				StringName(modifier_data.source_copy_id),
				StringName(modifier_data.source_definition_id)
			))
		player.pending_manipulation = player_data.get("pending_manipulation", {}).duplicate(true)
		player.abilities_disabled = player_data.get("abilities_disabled", false)
		var avatar := GameTypes.canonical_avatar_id(str(player_data.get("avatar_id", "")))
		player.avatar_id = avatar if avatar in GameTypes.AVATAR_IDS else ""
		player.zetty_enabled = bool(player_data.get("zetty_enabled", false))
		for raw_selection: Dictionary in player_data.get("staged_submission", []):
			var selection: Dictionary = raw_selection.duplicate(true)
			if not selection.has("joker_choices"):
				selection["joker_choices"] = []
			player.staged_submission.append(selection)
		player.has_staged_submission = player_data.get("has_staged_submission", false)
		var deadline_submission: Variant = player_data.get("deadline_submission")
		if deadline_submission is Array:
			player.deadline_submission = deadline_submission.duplicate(true)
		player.hand_locked = player_data.get("hand_locked", false)
		for submitted_id: String in player_data.get("submitted_card_ids", []):
			for card in player.hand:
				if card.card_id == StringName(submitted_id):
					player.submitted_cards.append(card)
					break
		for face_data: Dictionary in player_data.get("submitted_faces", []):
			player.submitted_faces.append(state._deserialize_face(face_data))
		player.submitted_card_views.assign(
			player_data.get("submitted_card_views", []).duplicate(true)
		)
		player.submission_revealed = player_data.get("submission_revealed", false)
		player.locked_normal = state._deserialize_normal_result(player_data.get("locked_normal"))
		player.locked_context = state._deserialize_context_result(player_data.get("locked_context"))
		player.provisional_score = state._deserialize_score_breakdown(player_data.get("provisional_score"))
		for ability_id: String in player_data.get("completed_manipulation_ids", []):
			player.completed_manipulation_ids.append(StringName(ability_id))
		for card_id: String in player_data.get("submission_locked_card_ids", []):
			player.submission_locked_card_ids.append(StringName(card_id))
		player.finalized_score = player_data.get("finalized_score", 0)
		player.end_discard_complete = player_data.get("end_discard_complete", false)
		for copy_id: String in player_data.get("end_discard_copy_ids", []):
			player.end_discard_copy_ids.append(StringName(copy_id))
		player.activation_round = player_data.get("activation_round", 0)
		player.disconnect_deadline_msec = player_data.get("disconnect_deadline_msec", -1)
		player.reconnect_token = player_data.get("reconnect_token", "")
		state.players[player.player_id] = player
	state.round_number = data.round_number
	state.context_direction = data.context_direction
	state.phase = data.phase
	state.winner_id = StringName(data.winner_id)
	state.end_reason = str(data.get("end_reason", ""))
	state.match_complete = data.match_complete
	state.start_ability_drawn_round = data.start_ability_drawn_round
	state.start_prepared_round = data.get("start_prepared_round", 0)
	state.phase_started_msec = data.get("phase_started_msec", -1)
	state.phase_deadline_msec = data.get("phase_deadline_msec", -1)
	state.reaction_deadline_msec = data.get("reaction_deadline_msec", -1)
	state.last_round_winner_id = StringName(data.get("last_round_winner_id", ""))
	state.host_player_id = StringName(data.get("host_player_id", ""))
	state.frozen = data.get("frozen", false)
	state.freeze_started_msec = data.get("freeze_started_msec", -1)
	state.next_full_card_sequence = data.get("next_full_card_sequence", 1)
	for player_id: String in data.get("accepted_command_ids", {}):
		var accepted := {}
		for command_id: String in data.accepted_command_ids[player_id]:
			accepted[StringName(command_id)] = true
		state.accepted_command_ids[StringName(player_id)] = accepted
	for player_id in state.players:
		if not state.accepted_command_ids.has(player_id):
			state.accepted_command_ids[player_id] = {}
	for player_id: String in data.get("start_requests", {}):
		var request := {}
		for context: String in data.start_requests[player_id]:
			request[int(context)] = data.start_requests[player_id][context]
		state.start_requests[StringName(player_id)] = request
	state.public_history.assign(data.get("public_history", []).duplicate(true))
	while state.public_history.size() > PUBLIC_HISTORY_LIMIT:
		state.public_history.pop_front()
	state.refresh_joker_defaults()
	return state


func _serialize_face(face: ScoringTypes.SelectedCardFace) -> Dictionary:
	return {
		"card_id": str(face.card_id), "half_index": face.half_index,
		"rank": face.rank, "suit": face.suit, "joker": face.is_joker,
	}


func _deserialize_face(data: Dictionary) -> ScoringTypes.SelectedCardFace:
	return ScoringTypes.SelectedCardFace.new(
		StringName(data.card_id), data.half_index, data.rank, data.suit, data.get("joker", false)
	)


func _serialize_normal_result(value: Variant) -> Variant:
	if value == null:
		return null
	var matched: Array = []
	for face in value.matched_faces:
		matched.append(_serialize_face(face))
	var submitted: Array = []
	for face in value.submitted_faces:
		submitted.append(_serialize_face(face))
	var components: Array = []
	for component in value.components: components.append(_serialize_component(component))
	return {
		"is_valid": value.is_valid, "category_id": str(value.category_id),
		"priority": value.priority, "multiplier_numerator": value.multiplier.numerator,
		"multiplier_denominator": value.multiplier.denominator,
		"matched_faces": matched, "submitted_faces": submitted,
		"tie_break": Array(value.tie_break), "components": components,
	}


func _deserialize_normal_result(value: Variant) -> Variant:
	if value == null:
		return null
	var data: Dictionary = value
	var matched: Array[ScoringTypes.SelectedCardFace] = []
	for face: Dictionary in data.matched_faces:
		matched.append(_deserialize_face(face))
	var submitted: Array[ScoringTypes.SelectedCardFace] = []
	for face: Dictionary in data.submitted_faces:
		submitted.append(_deserialize_face(face))
	var components: Array[ScoringTypes.MultiplierComponent] = []
	for component: Dictionary in data.get("components", []):
		components.append(_deserialize_component(component))
	return ScoringTypes.NormalHandResult.new(
		data.is_valid, StringName(data.category_id), data.priority,
		Rational.new(data.multiplier_numerator, data.multiplier_denominator),
		matched, submitted, PackedInt32Array(data.tie_break), components
	)


func _serialize_context_result(value: Variant) -> Variant:
	if value == null:
		return null
	var counts := {}
	for context in value.counts:
		counts[str(context)] = value.counts[context]
	return {
		"category_id": str(value.category_id), "priority": value.priority,
		"multiplier_numerator": value.multiplier.numerator,
		"multiplier_denominator": value.multiplier.denominator, "counts": counts,
		"broad_category_id": str(value.broad_category_id),
		"component": _serialize_component(value.component) if value.component != null else null,
	}


func _deserialize_context_result(value: Variant) -> Variant:
	if value == null:
		return null
	var data: Dictionary = value
	var counts := {}
	for context: String in data.counts:
		counts[int(context)] = data.counts[context]
	var component = _deserialize_component(data.component) if data.get("component") != null else null
	return ScoringTypes.ContextHandResult.new(
		StringName(data.category_id), data.priority,
		Rational.new(data.multiplier_numerator, data.multiplier_denominator), counts,
		StringName(data.get("broad_category_id", "")), component
	)


func _serialize_score_breakdown(value: Variant) -> Variant:
	if value == null:
		return null
	var card_components: Array = []
	for component in value.card_hand_components: card_components.append(_serialize_component(component))
	var context_components: Array = []
	for component in value.context_hand_components: context_components.append(_serialize_component(component))
	var field_components: Array = []
	for component in value.field_components: field_components.append(_serialize_component(component))
	var modifiers: Array = []
	for modifier in value.applied_modifiers: modifiers.append(_serialize_factor_modifier(modifier))
	return {
		"base_value": value.base_value,
		"card_hand_components": card_components, "context_hand_components": context_components,
		"field_components": field_components, "applied_modifiers": modifiers,
		"card_hand_unclamped": _serialize_rational(value.card_hand_unclamped),
		"card_hand_factor": _serialize_rational(value.card_hand_factor),
		"context_hand_unclamped": _serialize_rational(value.context_hand_unclamped),
		"context_hand_factor": _serialize_rational(value.context_hand_factor),
		"field_unclamped": _serialize_rational(value.field_unclamped),
		"field_factor": _serialize_rational(value.field_factor),
		"raw_score": _serialize_rational(value.raw_score), "final_score": value.final_score,
	}


func _deserialize_score_breakdown(value: Variant) -> Variant:
	if value == null:
		return null
	var data: Dictionary = value
	var card_components: Array[ScoringTypes.MultiplierComponent] = []
	for component: Dictionary in data.card_hand_components: card_components.append(_deserialize_component(component))
	var context_components: Array[ScoringTypes.MultiplierComponent] = []
	for component: Dictionary in data.context_hand_components: context_components.append(_deserialize_component(component))
	var field_components: Array[ScoringTypes.MultiplierComponent] = []
	for component: Dictionary in data.field_components: field_components.append(_deserialize_component(component))
	var modifiers: Array[ScoringTypes.FactorModifier] = []
	for modifier: Dictionary in data.applied_modifiers: modifiers.append(_deserialize_factor_modifier(modifier))
	return ScoringTypes.ScoreBreakdown.new(
		data.base_value, card_components, context_components, field_components, modifiers,
		_deserialize_rational(data.card_hand_unclamped), _deserialize_rational(data.card_hand_factor),
		_deserialize_rational(data.context_hand_unclamped), _deserialize_rational(data.context_hand_factor),
		_deserialize_rational(data.field_unclamped), _deserialize_rational(data.field_factor),
		_deserialize_rational(data.raw_score), data.final_score
	)


func _serialize_component(value: ScoringTypes.MultiplierComponent) -> Dictionary:
	return {"factor_id": str(value.factor_id), "category_id": str(value.category_id),
		"source_definition_id": str(value.source_definition_id), "value": _serialize_rational(value.value)}


func _deserialize_component(data: Dictionary) -> ScoringTypes.MultiplierComponent:
	return ScoringTypes.MultiplierComponent.new(StringName(data.factor_id), StringName(data.category_id),
		StringName(data.source_definition_id), _deserialize_rational(data.value))


func _serialize_factor_modifier(value: ScoringTypes.FactorModifier) -> Dictionary:
	return {"factor_id": str(value.factor_id), "category_id": str(value.category_id),
		"delta": _serialize_rational(value.delta), "source_copy_id": str(value.source_copy_id),
		"source_definition_id": str(value.source_definition_id)}


func _deserialize_factor_modifier(data: Dictionary) -> ScoringTypes.FactorModifier:
	return ScoringTypes.FactorModifier.new(StringName(data.factor_id), StringName(data.category_id),
		_deserialize_rational(data.delta), StringName(data.source_copy_id), StringName(data.source_definition_id))


func _serialize_rational(value: Rational) -> Dictionary:
	return {"numerator": value.numerator, "denominator": value.denominator}


func _deserialize_rational(data: Dictionary) -> Rational:
	return Rational.new(data.numerator, data.denominator)


func _build_piles() -> Dictionary:
	var result := {}
	for context in range(GameTypes.Context.RISE, GameTypes.Context.FALL + 1):
		var cards: Array[HalfCardState] = []
		for rank in range(1, MAX_CONTEXT_RANK + 1):
			for suit in range(GameTypes.Suit.MOUNTAIN, GameTypes.Suit.SEA + 1):
				for copy_index in range(CONTEXT_CARD_COPIES):
					cards.append(HalfCardState.new(
						StringName("%d-%d-%d-%d" % [context, rank, suit, copy_index]),
						context, rank, suit
					))
		cards.append(HalfCardState.new(
			StringName("joker-%d" % context), context, 0, HalfCardState.NO_SUIT,
			GameTypes.HalfKind.JOKER
		))
		var shuffled: Array[HalfCardState] = []
		shuffled.assign(rng.shuffle(cards))
		result[context] = ContextPile.new(context, shuffled)
	return result


func _set_winner(player_id: StringName, reason: String = "victory_target") -> void:
	winner_id = player_id
	end_reason = reason
	match_complete = true
	phase = GameTypes.Phase.COMPLETE


static func _new_state() -> MatchState:
	var script: Script = load("res://src/core/match/match_state.gd")
	var state: MatchState = script.new()
	return state


func _serialize_half(card: HalfCardState) -> Dictionary:
	var data := {
		"copy_id": str(card.copy_id), "base_context": card.base_context,
		"base_rank": card.base_rank, "base_suit": card.base_suit, "kind": card.kind,
		"effective_context": card.effective_context(), "effective_rank": card.effective_rank(),
		"effective_suit": card.effective_suit(),
	}
	if card.joker_override:
		data["joker_override"] = true
	if card.is_joker() and card.joker_context != HalfCardState.NO_OVERRIDE:
		data["joker_context"] = card.joker_context
	if card.is_joker() and card.joker_suit != HalfCardState.NO_SUIT:
		data["joker_suit"] = card.joker_suit
		data["joker_rank"] = card.joker_rank
	return data


func _serialize_halves(cards: Array[HalfCardState]) -> Array:
	var result: Array = []
	for card in cards: result.append(_serialize_half(card))
	return result


func _deserialize_halves(items: Array) -> Array[HalfCardState]:
	var result: Array[HalfCardState] = []
	for data: Dictionary in items: result.append(_deserialize_half(data))
	return result


func _deserialize_half(data: Dictionary) -> HalfCardState:
	var card := HalfCardState.new(
		StringName(data.copy_id), data.base_context, data.base_rank, data.base_suit,
		data.get("kind", GameTypes.HalfKind.NORMAL)
	)
	if data.get("joker_override", false):
		card.make_joker()
	elif not card.is_joker() and (
		data.effective_context != data.base_context or data.effective_rank != data.base_rank
		or data.effective_suit != data.base_suit
	):
		card.apply_overrides(data.effective_context, data.effective_rank, data.effective_suit)
	if card.is_joker() and data.has("joker_context"):
		if data.has("joker_suit"):
			card.set_joker_choice(data.joker_context, data.joker_suit, data.get("joker_rank", 0))
		else:
			card.initialize_joker_context(data.joker_context)
	return card


func _serialize_full_card(card: FullCardState) -> Dictionary:
	return {"card_id": str(card.card_id), "first": _serialize_half(card.first), "second": _serialize_half(card.second)}


func _deserialize_full_card(data: Dictionary) -> FullCardState:
	return FullCardState.new(
		StringName(data.card_id), _deserialize_half(data.first), _deserialize_half(data.second)
	)
