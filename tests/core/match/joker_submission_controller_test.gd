extends "res://tests/test_case.gd"

const GameTypes = preload("res://src/core/common/game_types.gd")
const Rational = preload("res://src/core/common/rational.gd")
const HalfCardState = preload("res://src/core/cards/half_card_state.gd")
const FullCardState = preload("res://src/core/cards/full_card_state.gd")
const AbilityCatalog = preload("res://src/core/abilities/ability_catalog.gd")
const AbilityDefinition = preload("res://src/core/abilities/ability_definition.gd")
const NormalHandDefinition = preload("res://src/core/scoring/normal_hand_definition.gd")
const ContextHandDefinition = preload("res://src/core/scoring/context_hand_definition.gd")
const CommandKinds = preload("res://src/core/commands/command_kinds.gd")
const GameCommand = preload("res://src/core/commands/game_command.gd")
const EventKinds = preload("res://src/core/events/event_kinds.gd")
const MatchConfig = preload("res://src/core/match/match_config.gd")
const MatchState = preload("res://src/core/match/match_state.gd")
const MatchController = preload("res://src/core/match/match_controller.gd")
const SnapshotProjector = preload("res://src/core/match/snapshot_projector.gd")


func test_joker_staging_lock_and_reveal_use_sanitized_resolved_faces() -> void:
	var state := _hand_play_state(71)
	state.active_context = GameTypes.Context.FALL
	var joker := _joker_card(&"fixture-joker", state.active_context)
	state.players[&"one"].hand[0] = joker
	var controller := MatchController.new(state)
	var choices := [{
		"half_index": 0,
		"context": GameTypes.Context.FALL,
		"suit": GameTypes.Suit.SEA,
		"rank": 9,
	}]

	var staged := controller.submit(_stage(
		&"stage-joker", &"one", [_selection(joker.card_id, 0, choices)]
	), 1)
	assert_true(staged.accepted)
	assert_eq(state.players[&"one"].staged_submission[0]["joker_choices"], choices)
	assert_true(controller.submit(_lock(&"lock-one", &"one"), 2).accepted)
	assert_eq(controller.submit(_stage(
		&"revise-locked", &"one", []
	), 3).error_code, &"hand_already_locked")
	controller.submit(_stage(&"pass-two", &"two", []), 2)
	var resolved := controller.submit(_lock(&"lock-two", &"two"), 3)

	var player = state.players[&"one"]
	assert_eq(player.submitted_faces[0].rank, 9)
	assert_eq(player.submitted_faces[0].suit, GameTypes.Suit.SEA)
	assert_eq(player.provisional_score.base_value, 0)
	assert_eq(player.submitted_card_views.size(), 1)
	var resolved_joker: Dictionary = player.submitted_card_views[0]["halves"][0]
	assert_eq(resolved_joker["context"], GameTypes.Context.FALL)
	assert_eq(resolved_joker["rank"], 9)
	assert_eq(resolved_joker["suit"], GameTypes.Suit.SEA)
	assert_eq(resolved_joker["joker"], true)
	assert_eq(joker.first.base_context, GameTypes.Context.FLOURISH)
	assert_eq(joker.first.base_rank, 0)
	assert_eq(joker.first.base_suit, HalfCardState.NO_SUIT)

	var reveal = _player_event(resolved.events, EventKinds.HAND_REVEALED, &"one")
	assert_eq(reveal.payload.cards, player.submitted_card_views)
	var reveal_text := str(reveal.payload.cards)
	assert_eq(reveal_text.find("copy_id"), -1)
	assert_eq(reveal_text.find("base_context"), -1)
	assert_eq(reveal_text.find("joker_choices"), -1)
	var restored := MatchState.from_dict(state.to_dict())
	assert_true(restored.players[&"one"].submitted_faces[0].is_joker)


func test_invalid_joker_replacement_preserves_previous_draft_and_missing_default_rejects() -> void:
	var state := _hand_play_state(72)
	var joker := _joker_card(&"fixture-joker", state.active_context)
	state.players[&"one"].hand[0] = joker
	var controller := MatchController.new(state)
	var valid := [_selection(joker.card_id, 0, [{
		"half_index": 0,
		"context": GameTypes.Context.RISE,
		"suit": GameTypes.Suit.MOUNTAIN,
	}])]
	assert_true(controller.submit(_stage(&"valid", &"one", valid), 1).accepted)
	var before: Array = state.players[&"one"].staged_submission.duplicate(true)

	var missing := controller.submit(_stage(
		&"missing", &"one", [{"card_id": joker.card_id, "half_index": 0}]
	), 2)
	assert_eq(missing.error_code, &"joker_choice_required")
	assert_eq(state.players[&"one"].staged_submission, before)

	var invalid := controller.submit(_stage(
		&"invalid", &"one", [_selection(joker.card_id, 0, [{
			"half_index": 0,
			"context": GameTypes.Context.RISE,
			"suit": 99,
		}])]
	), 3)
	assert_eq(invalid.error_code, &"invalid_joker_suit")
	assert_eq(state.players[&"one"].staged_submission, before)
	var inactive := controller.submit(_stage(
		&"inactive", &"one", [_selection(joker.card_id, 0, [{
			"half_index": 0, "context": GameTypes.Context.FALL, "suit": GameTypes.Suit.MOUNTAIN,
		}])]
	), 4)
	assert_eq(inactive.error_code, &"joker_context_not_active")
	assert_eq(state.players[&"one"].staged_submission, before)


func test_double_joker_lock_resolves_inactive_bottom_choice() -> void:
	var state := _hand_play_state(73)
	var card := FullCardState.new(
		&"double-joker",
		_joker_half(&"joker-a", GameTypes.Context.RISE),
		_joker_half(&"joker-b", GameTypes.Context.FLOURISH),
	)
	state.players[&"one"].hand[0] = card
	var controller := MatchController.new(state)
	var choices := [
		{"half_index": 0, "context": GameTypes.Context.RISE, "suit": GameTypes.Suit.MOUNTAIN},
		{"half_index": 1, "context": GameTypes.Context.FALL, "suit": GameTypes.Suit.CLOUD},
	]
	var staged := controller.submit(_stage(
		&"stage-one", &"one", [_selection(card.card_id, 0, choices)]
	), 1)
	assert_true(staged.accepted)
	if not staged.accepted:
		return
	var inactive_top := {"card_id": card.card_id, "half_index": 0, "context": GameTypes.Context.FALL, "suit": 0}
	assert_eq(controller.submit(GameCommand.new(&"inactive-top", &"one", &"configure_joker", inactive_top), 1).error_code,
		&"joker_context_not_active")
	controller.submit(_stage(&"pass-two", &"two", []), 1)
	controller.submit(_lock(&"lock-one", &"one"), 2)
	controller.submit(_lock(&"lock-two", &"two"), 2)

	var player = state.players[&"one"]
	assert_eq(player.submitted_faces[0].suit, GameTypes.Suit.MOUNTAIN)
	assert_eq(player.locked_context.counts[GameTypes.Context.RISE], 1)
	assert_eq(player.locked_context.counts[GameTypes.Context.FALL], 1)
	assert_eq(player.submitted_card_views[0]["halves"][0]["context"], GameTypes.Context.RISE)
	assert_eq(player.submitted_card_views[0]["halves"][1]["context"], GameTypes.Context.FALL)


func test_replacing_or_passing_clears_staged_joker_choices() -> void:
	var state := _hand_play_state(74)
	state.active_context = GameTypes.Context.FLOURISH
	var joker := _joker_card(&"fixture-joker", state.active_context)
	var ordinary := _normal_card(&"ordinary", state.active_context)
	state.players[&"one"].hand[0] = joker
	state.players[&"one"].hand[1] = ordinary
	var controller := MatchController.new(state)
	controller.submit(_stage(
		&"joker", &"one", [_selection(joker.card_id, 0, [{
			"half_index": 0,
			"context": GameTypes.Context.FLOURISH,
			"suit": GameTypes.Suit.CLOUD,
		}])]
	), 1)

	assert_true(controller.submit(_stage(
		&"ordinary", &"one", [{"card_id": ordinary.card_id, "half_index": 0}]
	), 2).accepted)
	assert_eq(state.players[&"one"].staged_submission.size(), 1)
	assert_eq(state.players[&"one"].staged_submission[0]["card_id"], ordinary.card_id)
	assert_eq(state.players[&"one"].staged_submission[0]["joker_choices"], [])

	assert_true(controller.submit(_stage(&"pass", &"one", []), 3).accepted)
	assert_true(state.players[&"one"].staged_submission.is_empty())
	var owner := SnapshotProjector.for_recipient(state, &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	assert_eq(owner.private_hand[0].first.get("joker_suit", -1), GameTypes.Suit.CLOUD)


func test_unstaged_joker_configuration_is_private_and_survives_round_trip() -> void:
	var state := _hand_play_state(74)
	state.active_context = GameTypes.Context.FALL
	var joker := _joker_card(&"flexible-joker", state.active_context)
	state.players[&"one"].hand[0] = joker
	var controller := MatchController.new(state)
	var payload := {"card_id": joker.card_id, "half_index": 0, "context": 2, "suit": 1, "rank": 6}
	var kind := &"configure_joker"
	assert_false(controller.submit(GameCommand.new(&"foreign", &"two", kind, payload), 1).accepted)
	var inactive := payload.merged({"context": GameTypes.Context.RISE}, true)
	assert_true(controller.submit(GameCommand.new(&"inactive", &"one", kind, inactive), 1).accepted)
	assert_true(controller.submit(GameCommand.new(&"configure", &"one", kind, payload), 2).accepted)
	assert_true(state.players[&"one"].staged_submission.is_empty())
	payload.suit = 2
	assert_true(controller.submit(GameCommand.new(&"reconfigure", &"one", kind, payload), 3).accepted)
	var restored := MatchState.from_dict(state.to_dict())
	var owner := SnapshotProjector.for_recipient(restored, &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	var spectator := SnapshotProjector.for_recipient(restored, &"", GameTypes.RecipientRole.SPECTATOR)
	assert_eq(owner.private_hand[0].first.get("joker_context", -1), GameTypes.Context.FALL)
	assert_eq(owner.private_hand[0].first.get("joker_suit", -1), GameTypes.Suit.SEA)
	assert_eq(owner.private_hand[0].first.get("joker_rank", -1), 6)
	assert_false(JSON.stringify(spectator).contains("joker_suit"))
	assert_false(JSON.stringify(spectator).contains("joker_rank"))
	joker.leave_hand()
	owner = SnapshotProjector.for_recipient(state, &"one", GameTypes.RecipientRole.ACTIVE_PLAYER)
	assert_false(owner.private_hand[0].first.has("joker_suit"))


func test_timeout_defaults_incomplete_internal_joker_draft_to_pass() -> void:
	var state := _hand_play_state(75)
	var joker := _joker_card(&"fixture-joker", state.active_context)
	state.players[&"one"].hand[0] = joker
	state.players[&"one"].staged_submission.assign([{
		"card_id": joker.card_id, "half_index": 0, "joker_choices": [],
	}])
	state.players[&"one"].has_staged_submission = true
	var controller := MatchController.new(state)
	controller.tick(0)

	controller.tick(5001)

	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	assert_true(state.players[&"one"].submitted_cards.is_empty())
	assert_true(state.players[&"one"].submitted_card_views.is_empty())
	assert_true(state.players[&"one"].staged_submission.is_empty())


func test_round_cleanup_clears_resolved_views() -> void:
	var state := _hand_play_state(76)
	var joker := _joker_card(&"fixture-joker", state.active_context)
	state.players[&"one"].hand[0] = joker
	var controller := MatchController.new(state)
	controller.submit(_stage(
		&"stage-one", &"one", [_selection(joker.card_id, 0, [{
			"half_index": 0,
			"context": GameTypes.Context.RISE,
			"suit": GameTypes.Suit.MOUNTAIN,
		}])]
	), 1)
	controller.submit(_stage(&"pass-two", &"two", []), 1)
	controller.submit(_lock(&"lock-one", &"one"), 2)
	controller.submit(_lock(&"lock-two", &"two"), 2)
	assert_eq(state.players[&"one"].submitted_card_views.size(), 1)

	controller.submit(_ready(&"ready-one", &"one"), 3)
	controller.submit(_ready(&"ready-two", &"two"), 3)
	controller.tick(state.phase_deadline_msec)

	assert_true(state.players[&"one"].submitted_card_views.is_empty())


func test_suit_imprint_affects_both_halves_including_a_joker() -> void:
	var state := _hand_play_state(77)
	var joker := _joker_card(&"fixture-joker", state.active_context)
	state.players[&"one"].hand[0] = joker
	for definition in AbilityCatalog.manipulation_definitions(1):
		if definition.id == &"suit_imprint":
			state.players[&"one"].ability_hand[0].definition = definition
			break
	var ability = state.players[&"one"].ability_hand[0]
	var controller := MatchController.new(state)
	assert_true(controller.submit(GameCommand.new(
		&"begin", &"one", CommandKinds.STAGE_MANIPULATION, {"copy_id": ability.copy_id}
	), 10).accepted)
	var committed := controller.submit(GameCommand.new(
		&"commit-joker", &"one", CommandKinds.COMMIT_MANIPULATION, {
			"choices": {
				"cards": [str(joker.card_id)],
				"suit": [GameTypes.Suit.SEA],
			},
		}
	), 11)

	assert_true(committed.accepted)
	assert_true(joker.first.is_joker())
	assert_eq(joker.first.effective_rank(), 1)
	assert_eq(joker.first.effective_suit(), GameTypes.Suit.SEA)
	assert_eq(joker.second.effective_suit(), GameTypes.Suit.SEA)
	assert_false(state.players[&"one"].ability_hand.has(ability))
	assert_true(state.players[&"one"].pending_manipulation.is_empty())


func test_suit_exchange_atomically_uses_a_targeted_joker_draft() -> void:
	var state := _hand_play_state(78)
	var player: PlayerState = state.players[&"one"]
	var card := _joker_card(&"fixture-joker", state.active_context)
	player.hand[0] = card
	for definition in AbilityCatalog.manipulation_definitions(1):
		if definition.id == &"suit_exchange":
			player.ability_hand[0].definition = definition
			break
	var ability := player.ability_hand[0]
	var controller := MatchController.new(state)
	assert_true(controller.submit(GameCommand.new(
		&"begin", &"one", CommandKinds.STAGE_MANIPULATION, {"copy_id": ability.copy_id}
	), 10).accepted)
	var original_suit := card.second.effective_suit()
	var chosen_suit := (original_suit + 1) % 3
	var prep := {"card_id": str(card.card_id), "half_index": 0,
		"context": state.active_context, "suit": chosen_suit, "rank": 8}
	var payload := {"choices": {"halves": [
		{"card_id": str(card.card_id), "half_index": 0},
		{"card_id": str(card.card_id), "half_index": 1},
	]}, "joker_choices": [prep]}
	var spoofed := payload.duplicate(true)
	spoofed.joker_choices[0]["card_id"] = "not-targeted"
	var rejected := controller.submit(GameCommand.new(
		&"reject", &"one", CommandKinds.COMMIT_MANIPULATION, spoofed
	), 11)
	assert_eq(rejected.error_code, &"invalid_manipulation_joker_target")
	assert_eq(card.first.effective_rank(), 1)
	assert_true(player.ability_hand.has(ability))

	var result := controller.submit(GameCommand.new(
		&"commit", &"one", CommandKinds.COMMIT_MANIPULATION, payload
	), 12)
	assert_true(result.accepted)
	assert_true(card.first.is_joker())
	assert_eq(card.first.effective_context(), state.active_context)
	assert_eq(card.first.effective_rank(), 8)
	assert_eq(card.first.effective_suit(), original_suit)
	assert_eq(card.second.effective_suit(), chosen_suit)
	assert_false(player.ability_hand.has(ability))


func test_explicit_lock_preserves_invalid_draft_but_timeout_defaults_it_to_pass() -> void:
	var state := _hand_play_state(78)
	var ordinary := _normal_card(&"ordinary", state.active_context)
	ordinary.second.apply_overrides(
		state.active_context, ordinary.second.effective_rank(), ordinary.second.effective_suit()
	)
	state.players[&"one"].hand[0] = ordinary
	var controller := MatchController.new(state)
	assert_true(controller.submit(_stage(
		&"stage", &"one", [{"card_id": ordinary.card_id, "half_index": 0}]
	), 1).accepted)
	var staged_before: Array = state.players[&"one"].staged_submission.duplicate(true)
	ordinary.first.apply_overrides(
		GameTypes.Context.FLOURISH, ordinary.first.effective_rank(), ordinary.first.effective_suit()
	)

	var rejected := controller.submit(_lock(&"explicit-lock", &"one"), 2)
	assert_false(rejected.accepted)
	assert_eq(rejected.error_code, &"selected_half_not_active")
	assert_false(state.players[&"one"].hand_locked)
	assert_eq(state.players[&"one"].staged_submission, staged_before)

	controller.tick(5002)
	assert_eq(state.phase, GameTypes.Phase.MAIN_2)
	assert_true(state.players[&"one"].staged_submission.is_empty())
	assert_true(state.players[&"one"].submitted_cards.is_empty())


func test_double_joker_choices_are_stored_in_half_index_order() -> void:
	var state := _hand_play_state(79)
	_enable_fall_resonance(state)
	var card := FullCardState.new(
		&"double-joker",
		_joker_half(&"joker-a", GameTypes.Context.RISE),
		_joker_half(&"joker-b", GameTypes.Context.FLOURISH),
	)
	state.players[&"one"].hand[0] = card
	var controller := MatchController.new(state)
	var reversed_choices := [
		{"half_index": 1, "context": GameTypes.Context.FALL, "suit": GameTypes.Suit.SEA},
		{"half_index": 0, "context": GameTypes.Context.RISE, "suit": GameTypes.Suit.MOUNTAIN},
	]
	assert_true(controller.submit(_stage(
		&"stage", &"one", [_selection(card.card_id, 1, reversed_choices)]
	), 1).accepted)

	var stored: Array = state.players[&"one"].staged_submission[0].joker_choices
	assert_eq(stored[0].half_index, 0)
	assert_eq(stored[1].half_index, 1)


func _enable_fall_resonance(state: MatchState) -> void:
	for definition in AbilityCatalog.field_designs():
		if definition.id == &"fall_resonance":
			var ability := AbilityState.new(&"fall-resonance-test-copy", definition)
			ability.move_to(AbilityState.Zone.HAND, &"one")
			state.ability_deck.play_field(ability, &"one")
			return


func _hand_play_state(seed_value: int) -> MatchState:
	var abilities: Array[AbilityDefinition] = []
	for index in range(12):
		abilities.append(AbilityDefinition.new(
			StringName("base-%d" % index), AbilityDefinition.Timing.HAND_SHAPE, [], &"noop"
		))
	var normal_definitions: Array[NormalHandDefinition] = [
		NormalHandDefinition.new(&"high_card", 10, 1, &"high_card", Rational.new(1, 1)),
		NormalHandDefinition.new(&"pair", 20, 2, &"pair", Rational.new(2, 1)),
	]
	var context_definitions: Array[ContextHandDefinition] = [
		ContextHandDefinition.new(
			&"abc", 20,
			{GameTypes.Context.RISE: 1, GameTypes.Context.FLOURISH: 1, GameTypes.Context.FALL: 1},
			Rational.new(2, 1)
		),
	]
	var config := MatchConfig.new(
		[&"one", &"two"], [], GameTypes.VictoryMode.SCORE_RACE, 100,
		GameTypes.InformationVisibility.PUBLIC,
		{GameTypes.Phase.START: 5000, GameTypes.Phase.MAIN_1: 5000,
		GameTypes.Phase.HAND_PLAY: 5000, GameTypes.Phase.MAIN_2: 5000,
		GameTypes.Phase.END: 2000}, 1000, 5000, 30000, abilities,
		normal_definitions, context_definitions
	)
	var state := MatchState.create(config, seed_value)
	state.phase = GameTypes.Phase.HAND_PLAY
	state.phase_started_msec = -1
	state.phase_deadline_msec = -1
	return state


func _joker_card(id: StringName, normal_context: int) -> FullCardState:
	return FullCardState.new(
		id,
		_joker_half(StringName("%s-joker" % id), GameTypes.Context.FLOURISH),
		HalfCardState.new(
			StringName("%s-normal" % id), normal_context, 5, GameTypes.Suit.MOUNTAIN
		),
	)


func _joker_half(id: StringName, origin_context: int) -> HalfCardState:
	return HalfCardState.new(
		id, origin_context, 0, HalfCardState.NO_SUIT, GameTypes.HalfKind.JOKER
	)


func _normal_card(id: StringName, context: int) -> FullCardState:
	return FullCardState.new(
		id,
		HalfCardState.new(StringName("%s-first" % id), context, 7, GameTypes.Suit.MOUNTAIN),
		HalfCardState.new(
			StringName("%s-second" % id), (context + 1) % 3, 4, GameTypes.Suit.CLOUD
		),
	)


func _selection(card_id: StringName, half_index: int, choices: Array) -> Dictionary:
	return {"card_id": card_id, "half_index": half_index, "joker_choices": choices}


func _stage(id: StringName, player_id: StringName, cards: Array) -> GameCommand:
	return GameCommand.new(id, player_id, CommandKinds.STAGE_HAND, {"cards": cards})


func _lock(id: StringName, player_id: StringName) -> GameCommand:
	return GameCommand.new(id, player_id, CommandKinds.LOCK_HAND)


func _ready(id: StringName, player_id: StringName) -> GameCommand:
	return GameCommand.new(id, player_id, CommandKinds.SET_READY, {"ready": true})


func _player_event(events: Array, kind: StringName, player_id: StringName):
	for event in events:
		if event.kind == kind and event.payload.player_id == str(player_id):
			return event
	return null
