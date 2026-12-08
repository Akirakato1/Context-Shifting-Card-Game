extends "res://tests/test_case.gd"

const GameTypes = preload("res://src/core/common/game_types.gd")
const Rational = preload("res://src/core/common/rational.gd")
const AbilityDefinition = preload("res://src/core/abilities/ability_definition.gd")
const NormalHandDefinition = preload("res://src/core/scoring/normal_hand_definition.gd")
const ContextHandDefinition = preload("res://src/core/scoring/context_hand_definition.gd")
const ScoringTypes = preload("res://src/core/scoring/scoring_types.gd")
const NormalHandEvaluator = preload("res://src/core/scoring/normal_hand_evaluator.gd")
const ContextHandEvaluator = preload("res://src/core/scoring/context_hand_evaluator.gd")
const ScoreCalculator = preload("res://src/core/scoring/score_calculator.gd")
const CommandKinds = preload("res://src/core/commands/command_kinds.gd")
const GameCommand = preload("res://src/core/commands/game_command.gd")
const EventKinds = preload("res://src/core/events/event_kinds.gd")
const MatchConfig = preload("res://src/core/match/match_config.gd")
const MatchState = preload("res://src/core/match/match_state.gd")
const MatchController = preload("res://src/core/match/match_controller.gd")
const SnapshotProjector = preload("res://src/core/match/snapshot_projector.gd")
const AbilityCatalog = preload("res://src/core/abilities/ability_catalog.gd")
const ContextHandCatalog = preload("res://src/core/scoring/context_hand_catalog.gd")


func test_main_two_allows_only_hand_shape_effects_and_does_not_reclassify() -> void:
	var state := _main_two_state(51)
	_set_ability(state, &"one", 0, _ability(&"buff", AbilityDefinition.Timing.HAND_SHAPE, &"factor_modifier"))
	_set_ability(state, &"two", 0, _field(&"weather"))
	var original_normal: StringName = state.players[&"one"].locked_normal.category_id
	var original_context: StringName = state.players[&"one"].locked_context.category_id
	var original_score: int = state.players[&"one"].provisional_score.final_score
	var controller := MatchController.new(state)
	controller.tick(0)

	var buff := controller.submit(_play(
		&"buff", &"one", state.players[&"one"].ability_hand[0].copy_id, &"one",
		{"operation": &"add", "numerator": 1, "denominator": 1}
	), 100)
	var field := controller.submit(_play(
		&"field", &"two", state.players[&"two"].ability_hand[0].copy_id
	), 101)

	assert_true(buff.accepted)
	assert_eq(field.error_code, &"ability_timing_not_allowed")
	assert_eq(state.players[&"one"].locked_normal.category_id, original_normal)
	assert_eq(state.players[&"one"].locked_context.category_id, original_context)
	assert_true(state.players[&"one"].provisional_score.final_score > original_score)
	controller.submit(_ready(&"r1", &"one"), 110)
	controller.submit(_ready(&"r2", &"two"), 120)
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	controller.tick(1100)
	assert_true(state.phase == GameTypes.Phase.END or state.phase == GameTypes.Phase.START)


func test_continue_during_review_waits_for_the_actual_ability_response_window() -> void:
	var state := _main_two_state(151)
	var one: PlayerState = state.players[&"one"]
	var two: PlayerState = state.players[&"two"]
	one.submission_revealed = true
	two.submission_revealed = true
	while one.ability_hand.size() > 1:
		state.ability_deck.discard(one.ability_hand.pop_back())
	while not two.ability_hand.is_empty():
		state.ability_deck.discard(two.ability_hand.pop_back())
	_set_ability(state, &"one", 0, _ability(&"buff", AbilityDefinition.Timing.HAND_SHAPE, &"factor_modifier"))
	var controller := MatchController.new(state)
	controller.tick(0)
	assert_true(controller.submit(_play(&"buff", &"one", one.ability_hand[0].copy_id, &"one"), 100).accepted)
	var result := controller.submit(GameCommand.new(&"continue", &"two", CommandKinds.SET_READY,
		{"ready": true, "skip_review": true}), 101)
	assert_true(result.accepted)
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	controller.tick(1099)
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	controller.tick(1100)
	assert_ne(state.phase, GameTypes.Phase.MAIN_2)


func test_end_rounds_once_cleans_played_cards_preserves_kept_overrides_and_ticks_fields() -> void:
	var state := _main_two_state(52)
	var played = state.players[&"one"].submitted_cards[0]
	var kept = _different_card(state.players[&"one"].hand, played.card_id)
	kept.first.apply_overrides(
		kept.first.effective_context(), 10, kept.first.effective_suit()
	)
	var played_half_ids := [played.first.copy_id, played.second.copy_id]
	_set_ability(state, &"two", 0, _field(&"lasting"))
	var field_card = state.players[&"two"].ability_hand[0]
	state.players[&"two"].ability_hand.erase(field_card)
	var field = state.ability_deck.play_field(field_card, &"two").field
	var controller := MatchController.new(state)

	var result: Variant = _ready_both(controller, 10)

	assert_eq(state.last_round_winner_id, &"one")
	assert_true(state.players[&"one"].finalized_score > state.players[&"two"].finalized_score)
	assert_false(state.players[&"one"].hand.has(played))
	assert_eq(kept.first.effective_rank(), 10)
	assert_eq(field.remaining_rounds, 1)
	assert_eq(state.round_number, 2)
	assert_eq(state.phase, GameTypes.Phase.START)
	for half_id in played_half_ids:
		var returned = _used_half(state, half_id)
		assert_true(returned != null)
		assert_eq(returned.effective_rank(), returned.base_rank)
	assert_true(_first_event(result.events, EventKinds.ROUND_FINALIZED) != null)
	for player_id in state.seat_order:
		assert_eq(state.players[player_id].factor_modifiers.size(), 0)


func test_end_uses_one_final_ceiling_factor_floor_and_nil_tie() -> void:
	var rounded := _main_two_state(53)
	_set_face_rank(rounded.players[&"one"], 1)
	_recalculate_locked(rounded, &"one")
	rounded.players[&"one"].factor_modifiers.assign([
		ScoringTypes.FactorModifier.new(&"card_hand", &"high_card", Rational.new(1, 2), &"fraction", &"fraction"),
		ScoringTypes.FactorModifier.new(&"card_hand", &"high_card", Rational.new(-1, 3), &"scale", &"scale"),
	])
	var rounded_controller := MatchController.new(rounded)
	_ready_both(rounded_controller, 10)
	assert_eq(rounded.players[&"one"].finalized_score, 2)

	var floored := _main_two_state(54)
	floored.players[&"one"].factor_modifiers.assign([
		ScoringTypes.FactorModifier.new(&"card_hand", &"high_card", Rational.new(-100, 1), &"penalty", &"penalty"),
	])
	var floor_controller := MatchController.new(floored)
	_ready_both(floor_controller, 10)
	assert_eq(floored.players[&"one"].finalized_score, 2)

	var tied := _main_two_state(55)
	_set_face_rank(tied.players[&"one"], 1)
	_set_face_rank(tied.players[&"two"], 1)
	_recalculate_locked(tied, &"one")
	_recalculate_locked(tied, &"two")
	var tie_controller := MatchController.new(tied)
	_ready_both(tie_controller, 10)
	assert_eq(tied.last_round_winner_id, &"")
	assert_eq(tied.players[&"one"].match_score, 0)
	assert_eq(tied.players[&"two"].match_score, 0)


func test_end_awards_both_victory_modes_and_unlocks_then_resets_rematch() -> void:
	var score_state := _main_two_state(56, GameTypes.VictoryMode.SCORE_RACE, 1)
	_give_extra_abilities(score_state, &"one", 3)
	var score_controller := MatchController.new(score_state)
	var result = _ready_both(score_controller, 10)
	var outcome = _first_event(result.events, EventKinds.ROUND_FINALIZED)
	assert_true(outcome != null)
	if outcome != null:
		assert_eq(outcome.payload.get("points_awarded"), outcome.payload.scores.one - outcome.payload.scores.two)
		assert_eq(score_state.players[&"one"].match_score, outcome.payload.get("points_awarded"))
	assert_true(score_state.match_complete)
	assert_eq(score_state.winner_id, &"one")
	assert_eq(score_state.phase, GameTypes.Phase.COMPLETE)
	assert_true(_first_event(result.events, EventKinds.MATCH_ENDED) != null)
	assert_false(score_state.config.match_started)

	var wins_state := _main_two_state(57, GameTypes.VictoryMode.ROUND_WIN_RACE, 1)
	_give_extra_abilities(wins_state, &"two", 3)
	var wins_controller := MatchController.new(wins_state)
	_ready_both(wins_controller, 10)
	assert_eq(wins_state.players[&"one"].round_wins, 1)
	assert_eq(wins_state.winner_id, &"one")
	assert_eq(wins_state.phase, GameTypes.Phase.COMPLETE)

	var occupants := wins_state.players.keys()
	wins_controller.reset_for_rematch(99)
	assert_eq(wins_controller.state.players.keys(), occupants)
	assert_eq(wins_controller.state.active_context, GameTypes.Context.RISE)
	assert_eq(wins_controller.state.ability_deck.active_fields().size(), 0)
	assert_eq(wins_controller.state.players[&"one"].match_score, 0)
	assert_eq(wins_controller.state.players[&"one"].round_wins, 0)
	assert_false(wins_controller.state.config.match_started)


func test_score_race_awards_the_final_gap_after_applying_each_modifier_once() -> void:
	var state := _main_two_state(59)
	_stage_one_card(state, &"one", 10)
	_stage_one_card(state, &"two", 6)
	var winner = state.players[&"one"]
	winner.locked_normal = NormalHandEvaluator.evaluate(winner.submitted_faces, [
		NormalHandDefinition.new(&"high_card", 10, 1, &"high_card", Rational.new(2, 1)),
	])
	for definition in AbilityCatalog.hand_shape_designs():
		match definition.id:
			&"high_card_buff": _set_ability(state, &"one", 0, definition)
			&"high_card_nerf": _set_ability(state, &"two", 0, definition)
	var controller := MatchController.new(state)
	controller.tick(0)

	var buff := controller.submit(GameCommand.new(&"buff", &"one", CommandKinds.PLAY_PUBLIC_ABILITY, {
		"copy_id": winner.ability_hand[0].copy_id, "target_player_id": "one",
		"choices": {"target_player_id": ["one"]},
	}), 10)
	assert_true(buff.accepted, str(buff.error_code))
	assert_eq(winner.provisional_score.final_score, 25)
	var nerf := controller.submit(GameCommand.new(&"nerf", &"two", CommandKinds.PLAY_PUBLIC_ABILITY, {
		"copy_id": state.players[&"two"].ability_hand[0].copy_id, "target_player_id": "one",
		"choices": {"target_player_id": ["one"]},
	}), 20)
	assert_true(nerf.accepted, str(nerf.error_code))
	assert_eq(winner.provisional_score.final_score, 20)

	_ready_both(controller, 30)
	var outcome = _first_event(controller.tick(1020), EventKinds.ROUND_FINALIZED)
	assert_true(outcome != null)
	if outcome != null:
		assert_eq(outcome.payload.scores, {"one": 20, "two": 6})
		assert_eq(outcome.payload.get("winner_id"), "one")
		assert_eq(outcome.payload.get("points_awarded"), 14)
	assert_eq(winner.finalized_score, 20)
	assert_eq(winner.match_score, 14)


func test_two_context_buff_updates_main_two_for_five_rise_and_three_fall() -> void:
	var state := _main_two_state(58)
	var player = state.players[&"one"]
	player.locked_context = ContextHandEvaluator.evaluate_contexts(
		PackedInt32Array([0, 0, 0, 0, 0, 2, 2, 2]), ContextHandCatalog.definitions()
	)
	assert_eq(player.locked_context.category_id, &"rise_fall_3")
	player.provisional_score = ScoreCalculator.calculate(
		player.submitted_faces, player.locked_normal, player.locked_context, player.factor_modifiers
	)
	var previous: int = player.provisional_score.final_score
	var buff: AbilityDefinition
	for definition in AbilityCatalog.hand_shape_designs():
		if definition.id == &"two_context_buff":
			buff = definition
			break
	_set_ability(state, &"one", 0, buff)
	var controller := MatchController.new(state)
	var result := controller.submit(GameCommand.new(
		&"apply-mixed-buff", &"one", CommandKinds.PLAY_PUBLIC_ABILITY, {
			"copy_id": player.ability_hand[0].copy_id, "target_player_id": "one",
			"choices": {"target_player_id": ["one"]},
		}
	), 5)
	assert_true(result.accepted)
	assert_true(player.provisional_score.final_score > previous)
	assert_true(_first_event(result.events, EventKinds.PROVISIONAL_SCORE_UPDATED) != null)


func test_discards_are_confirmed_in_any_order_and_revealed_together() -> void:
	var state := _main_two_state(61)
	_give_extra_abilities(state, &"one", 1)
	_give_extra_abilities(state, &"two", 1)
	var controller := MatchController.new(state)
	_ready_both(controller, 10)
	var first_id: StringName = state.players[&"two"].ability_hand[0].copy_id
	var first := controller.submit(GameCommand.new(
		&"discard-two", &"two", CommandKinds.CHOOSE_ABILITY_DISCARDS, {"copy_ids": [first_id]}
	), 20)
	assert_true(first.accepted)
	assert_true(first.events.is_empty())
	assert_eq(state.phase, GameTypes.Phase.END)
	assert_eq(state.players[&"two"].ability_hand.size(), 3)
	var owner := SnapshotProjector.for_recipient(state, &"two", GameTypes.RecipientRole.ACTIVE_PLAYER)
	var other := SnapshotProjector.for_recipient(state, &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	assert_eq(owner.required_ability_discards, 0)
	assert_eq(owner.private_abilities.size(), 2)
	assert_eq(other.players[1].ability_count, 3)
	assert_true(other.players[1].discard_complete)
	assert_false(JSON.stringify(other).contains(str(first_id)))
	state = MatchState.from_dict(state.to_dict())
	controller = MatchController.new(state)
	var last := controller.submit(GameCommand.new(
		&"discard-one", &"one", CommandKinds.CHOOSE_ABILITY_DISCARDS,
		{"copy_ids": [state.players[&"one"].ability_hand[0].copy_id]}
	), 21)
	assert_true(last.accepted)
	assert_eq(last.events.filter(func(event): return event.kind == EventKinds.ABILITIES_DISCARDED).size(), 2)
	assert_eq(state.players[&"one"].ability_hand.size(), 2)
	assert_eq(state.players[&"two"].ability_hand.size(), 2)
	assert_false(state.players[&"two"].ability_hand.any(func(card): return card.copy_id == first_id))
	assert_eq(state.phase, GameTypes.Phase.START)


func test_confirmed_and_timeout_discards_reach_two_with_visibility_rules() -> void:
	var public_state := _main_two_state(58)
	_give_extra_abilities(public_state, &"one", 3)
	var public_controller := MatchController.new(public_state)
	_ready_both(public_controller, 10)
	assert_eq(public_state.phase, GameTypes.Phase.END)
	var discard_ids := [
		public_state.players[&"one"].ability_hand[0].copy_id,
		public_state.players[&"one"].ability_hand[1].copy_id,
		public_state.players[&"one"].ability_hand[2].copy_id,
	]
	var rejected := public_controller.submit(GameCommand.new(
		&"wrong-discard-count", &"one", CommandKinds.CHOOSE_ABILITY_DISCARDS,
		{"copy_ids": [discard_ids[0]]}
	), 19)
	assert_eq(rejected.error_code, &"incorrect_discard_count")
	assert_eq(public_state.players[&"one"].ability_hand.size(), 5)
	var confirmed := public_controller.submit(GameCommand.new(
		&"discard", &"one", CommandKinds.CHOOSE_ABILITY_DISCARDS,
		{"copy_ids": discard_ids}
	), 20)
	assert_eq(public_state.players[&"one"].ability_hand.size(), 2)
	for copy_id in discard_ids:
		assert_false(public_state.players[&"one"].ability_hand.any(func(ability):
			return ability.copy_id == copy_id
		))
	var public_discard = _first_event(confirmed.events, EventKinds.ABILITIES_DISCARDED)
	assert_true(public_discard.payload.has("ability_ids"))

	var private_state := _main_two_state(59, GameTypes.VictoryMode.SCORE_RACE, 100, GameTypes.InformationVisibility.PRIVATE)
	_give_extra_abilities(private_state, &"one", 3)
	var private_controller := MatchController.new(private_state)
	_ready_both(private_controller, 10)
	var timeout_events := private_controller.tick(private_state.phase_deadline_msec)
	assert_eq(private_state.players[&"one"].ability_hand.size(), 2)
	var public_count = _audience_event(timeout_events, EventKinds.ABILITIES_DISCARDED, &"public")
	var owner_detail = _recipient_event(timeout_events, EventKinds.ABILITIES_DISCARDED, &"one")
	assert_false(public_count.payload.has("ability_ids"))
	assert_true(owner_detail.payload.has("ability_ids"))


func test_disconnect_noticed_inside_end_is_applied_after_committed_award() -> void:
	var state := _main_two_state(60, GameTypes.VictoryMode.SCORE_RACE, 1)
	var controller := MatchController.new(state)
	controller.end_transaction_probe = func() -> void:
		controller.notify_player_disconnected(&"one")

	_ready_both(controller, 10)

	assert_eq(state.winner_id, &"")
	assert_true(state.players[&"one"].match_score >= 1)
	assert_false(state.players[&"one"].connected)


func _main_two_state(
	seed_value: int,
	mode: int = GameTypes.VictoryMode.SCORE_RACE,
	target: int = 100,
	visibility: int = GameTypes.InformationVisibility.PUBLIC
) -> MatchState:
	var abilities: Array[AbilityDefinition] = []
	for index in range(20): abilities.append(_ability(
		StringName("base-%d" % index), AbilityDefinition.Timing.HAND_SHAPE, &"noop"
	))
	var normals: Array[NormalHandDefinition] = [
		NormalHandDefinition.new(&"high_card", 10, 1, &"high_card", Rational.new(1, 1)),
	]
	var contexts: Array[ContextHandDefinition] = []
	var config := MatchConfig.new(
		[&"one", &"two"], [], mode, target, visibility,
		{GameTypes.Phase.START: 5000, GameTypes.Phase.MAIN_1: 5000,
		GameTypes.Phase.HAND_PLAY: 5000, GameTypes.Phase.MAIN_2: 5000,
		GameTypes.Phase.END: 2000}, 1000, 5000, 30000, abilities, normals, contexts
	)
	var state := MatchState.create(config, seed_value)
	for player_id in state.seat_order:
		state.ability_deck.discard(state.players[player_id].ability_hand.pop_back())
	state.phase = GameTypes.Phase.MAIN_2
	state.phase_started_msec = -1
	state.phase_deadline_msec = -1
	_stage_one_card(state, &"one", 2)
	_stage_one_card(state, &"two", 1)
	return state


func _stage_one_card(state: MatchState, player_id: StringName, rank: int) -> void:
	var player = state.players[player_id]
	var card = null
	var half = null
	var half_index := -1
	for candidate in player.hand:
		for candidate_index in range(2):
			var candidate_half = candidate.half_at(candidate_index)
			if not candidate_half.is_joker():
				card = candidate
				half = candidate_half
				half_index = candidate_index
				break
		if card != null:
			break
	assert(card != null, "fixture needs one non-Joker half")
	half.apply_overrides(state.active_context, rank, half.effective_suit())
	player.submitted_cards.assign([card])
	player.submitted_faces.assign([
		ScoringTypes.SelectedCardFace.new(card.card_id, half_index, rank, half.effective_suit())
	])
	_recalculate_locked(state, player_id)


func _recalculate_locked(state: MatchState, player_id: StringName) -> void:
	var player = state.players[player_id]
	player.locked_normal = NormalHandEvaluator.evaluate(player.submitted_faces, state.config.normal_definitions)
	player.locked_context = ContextHandEvaluator.evaluate(player.submitted_cards, state.config.context_definitions)
	player.provisional_score = ScoreCalculator.calculate(
		player.submitted_faces, player.locked_normal, player.locked_context, player.factor_modifiers
	)


func _set_face_rank(player, rank: int) -> void:
	player.submitted_faces[0].rank = rank


func _ready_both(controller: MatchController, now_msec: int):
	controller.tick(0)
	controller.submit(_ready(&"ready-one", &"one"), now_msec)
	return controller.submit(_ready(&"ready-two", &"two"), now_msec)


func _give_extra_abilities(state: MatchState, player_id: StringName, count: int) -> void:
	state.players[player_id].ability_hand.append_array(
		state.ability_deck.draw(player_id, count, state.rng)
	)


func _different_card(hand: Array, excluded_id: StringName):
	for card in hand:
		if card.card_id != excluded_id: return card
	return null


func _used_half(state: MatchState, half_id: StringName):
	for pile in state.piles.values():
		for half in pile.snapshot_used_cards():
			if half.copy_id == half_id: return half
	return null


func _ability(id: StringName, timing: int, effect_id: StringName) -> AbilityDefinition:
	var parameters := {}
	if effect_id == &"factor_modifier":
		parameters = {"factor_id": &"card_hand", "category_id": &"high_card", "numerator": 1, "denominator": 1}
	return AbilityDefinition.new(id, timing, [], effect_id, 0, &"", parameters)


func _field(id: StringName) -> AbilityDefinition:
	return AbilityDefinition.new(id, AbilityDefinition.Timing.FIELD, [], &"noop", 2)


func _set_ability(state: MatchState, player_id: StringName, index: int, definition: AbilityDefinition) -> void:
	state.players[player_id].ability_hand[index].definition = definition


func _ready(id: StringName, player_id: StringName) -> GameCommand:
	return GameCommand.new(id, player_id, CommandKinds.SET_READY, {"ready": true})


func _play(id: StringName, player_id: StringName, copy_id: StringName, target: StringName = &"", _effect: Dictionary = {}) -> GameCommand:
	return GameCommand.new(id, player_id, CommandKinds.PLAY_PUBLIC_ABILITY, {
		"copy_id": copy_id, "target_player_id": target,
	})


func _first_event(events: Array, kind: StringName):
	for event in events:
		if event.kind == kind: return event
	return null


func _audience_event(events: Array, kind: StringName, audience: StringName):
	for event in events:
		if event.kind == kind and event.audience == audience: return event
	return null


func _recipient_event(events: Array, kind: StringName, recipient: StringName):
	for event in events:
		if event.kind == kind and event.recipient_id == recipient: return event
	return null
