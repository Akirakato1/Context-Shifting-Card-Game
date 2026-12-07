class_name ManipulationResolver
extends RefCounted

const AbilityDefinition = preload("res://src/core/abilities/ability_definition.gd")
const FullCardState = preload("res://src/core/cards/full_card_state.gd")
const HalfCardState = preload("res://src/core/cards/half_card_state.gd")
const GameTypes = preload("res://src/core/common/game_types.gd")
const RandomSource = preload("res://src/core/common/random_source.gd")

const RANDOM_OPERATIONS := [&"random_suit", &"random_context", &"random_card_contexts", &"random_rank"]


static func uses_randomness(definition: AbilityDefinition) -> bool:
	return definition.timing == AbilityDefinition.Timing.HAND_MANIPULATION and (
		StringName(definition.effect_parameters.get("operation", "")) in RANDOM_OPERATIONS
	)


static func validate(
	definition: AbilityDefinition,
	hand: Array,
	choices: Dictionary
) -> StringName:
	var schema := definition.choice_schema
	var steps: Variant = schema.get("steps", [])
	if not steps is Array or steps.is_empty():
		return &"invalid_choice_schema"
	var expected_keys := {}
	for raw_step in steps:
		if not raw_step is Dictionary:
			return &"invalid_choice_schema"
		var key := str(raw_step.get("key", ""))
		if key.is_empty() or expected_keys.has(key):
			return &"invalid_choice_schema"
		expected_keys[key] = true
	var actual_keys := {}
	for raw_key in choices:
		actual_keys[str(raw_key)] = true
	if actual_keys.size() != expected_keys.size():
		return &"manipulation_choice_keys_mismatch"
	for key in expected_keys:
		if not actual_keys.has(key):
			return &"manipulation_choice_keys_mismatch"

	var cards_by_id := _cards_by_id(hand)
	for raw_step in steps:
		var step: Dictionary = raw_step
		var key := str(step.key)
		var selected: Variant = choices.get(key)
		if not selected is Array:
			return &"malformed_manipulation_choice"
		var count_error := _validate_count(step, selected.size())
		if not count_error.is_empty():
			return count_error
		var value_error := _validate_values(step, selected, cards_by_id)
		if not value_error.is_empty():
			return value_error
	return &""


static func apply(
	definition: AbilityDefinition,
	hand: Array,
	choices: Dictionary,
	rng: RandomSource,
	context_direction: int
) -> void:
	var cards_by_id := _cards_by_id(hand)
	var operation := StringName(definition.effect_parameters.get("operation", &""))
	match operation:
		&"context_exchange":
			var card := _selected_card(cards_by_id, choices.cards[0])
			var first_context := card.first.effective_context()
			_set_context(card.first, card.second.effective_context())
			_set_context(card.second, first_context)
		&"context_convergence":
			var card := _selected_card(cards_by_id, choices.cards[0])
			var target_index: int = choices.half_index[0]
			_set_context(card.half_at(target_index), card.half_at(1 - target_index).effective_context())
		&"suit_imprint":
			var card := _selected_card(cards_by_id, choices.cards[0])
			for half in [card.first, card.second]:
				_set_suit(half, choices.suit[0])
		&"suit_exchange":
			var first := _selected_half(cards_by_id, choices.halves[0])
			var second := _selected_half(cards_by_id, choices.halves[1])
			var first_suit := first.effective_suit()
			_set_suit(first, second.effective_suit())
			_set_suit(second, first_suit)
		&"shift_suit", &"random_suit":
			var suit_count := GameTypes.Suit.SEA + 1
			for selection: Dictionary in choices.halves:
				var half := _selected_half(cards_by_id, selection)
				var step := 1 if operation == &"shift_suit" else 1 + rng.pick_index(suit_count - 1)
				_set_suit(half, posmod(half.effective_suit() + step, suit_count))
		&"set_context", &"random_card_contexts", &"random_rank", &"shift_context", &"mirror_rank":
			for card_id in choices.cards:
				var card := _selected_card(cards_by_id, card_id)
				for half: HalfCardState in [card.first, card.second]:
					match operation:
						&"set_context":
							_set_context(half, definition.effect_parameters.context)
						&"random_card_contexts":
							_set_context(half, rng.pick_index(3))
						&"random_rank":
							var ranks: Array = definition.effect_parameters.ranks
							_set_rank(half, ranks[rng.pick_index(ranks.size())])
						&"shift_context":
							var step: int = context_direction * definition.effect_parameters.relative_direction
							_set_context(half, posmod(half.effective_context() + step, 3))
						&"mirror_rank":
							_set_rank(half, 11 - maxi(1, half.effective_rank()))
		&"random_context":
			for selection: Dictionary in choices.halves:
				_set_context(_selected_half(cards_by_id, selection), rng.pick_index(3))


static func targets_half(choices: Dictionary, card_id: StringName, half_index: int) -> bool:
	for id in choices.get("cards", []):
		if StringName(id) == card_id:
			return true
	for target: Dictionary in choices.get("halves", []):
		if StringName(target.card_id) == card_id and target.half_index == half_index:
			return true
	return false


static func validate_joker_choices(hand: Array, targets: Dictionary, choices: Variant) -> StringName:
	if not choices is Array or choices.size() > hand.size() * 2:
		return &"malformed_joker_choice"
	var cards := _cards_by_id(hand)
	var seen := {}
	for choice in choices:
		if not choice is Dictionary or not _is_identifier(choice.get("card_id")):
			return &"malformed_joker_choice"
		var half_index: Variant = choice.get("half_index")
		if not half_index is int or half_index not in [0, 1]:
			return &"invalid_joker_half_index"
		var id := StringName(choice.card_id)
		if not targets_half(targets, id, half_index):
			return &"invalid_manipulation_joker_target"
		var key := [id, half_index]
		if seen.has(key):
			return &"duplicate_joker_choice"
		seen[key] = true
		if not _selected_half(cards, choice).is_joker():
			return &"joker_choice_for_normal_half"
		var error := HalfCardState.joker_choice_error(choice.get("context"), choice.get("suit"), choice.get("rank"))
		if not error.is_empty():
			return error
	return &""


static func apply_joker_choices(hand: Array, choices: Array) -> void:
	if choices.is_empty():
		return
	var cards := _cards_by_id(hand)
	for choice: Dictionary in choices:
		_selected_half(cards, choice).set_joker_choice(choice.context, choice.suit, choice.rank)


static func _validate_count(step: Dictionary, selected_count: int) -> StringName:
	if step.has("count"):
		if not step.count is int or step.count <= 0:
			return &"invalid_choice_schema"
		return &"" if selected_count == step.count else &"manipulation_choice_count"
	if (
		not step.has("min_count") or not step.min_count is int
		or not step.has("max_count") or not step.max_count is int
		or step.min_count < 0 or step.max_count < step.min_count
	):
		return &"invalid_choice_schema"
	if selected_count < step.min_count or selected_count > step.max_count:
		return &"manipulation_choice_count"
	return &""


static func _validate_values(
	step: Dictionary,
	selected: Array,
	cards_by_id: Dictionary
) -> StringName:
	var kind := str(step.get("kind", ""))
	var seen := {}
	for value in selected:
		match kind:
			"full_card":
				if not _is_identifier(value):
					return &"malformed_manipulation_choice"
				var card_key := str(value)
				if seen.has(card_key):
					return &"duplicate_manipulation_target"
				seen[card_key] = true
				if not cards_by_id.has(card_key):
					return &"card_not_in_hand"
			"half_card":
				if not value is Dictionary or not _has_exact_half_keys(value):
					return &"malformed_manipulation_choice"
				if not _is_identifier(value.card_id):
					return &"malformed_manipulation_choice"
				if not value.half_index is int:
					return &"malformed_manipulation_choice"
				if value.half_index < 0 or value.half_index > 1:
					return &"invalid_half_index"
				var card_key := str(value.card_id)
				var half_key := "%s:%d" % [card_key, value.half_index]
				if seen.has(half_key):
					return &"duplicate_manipulation_target"
				seen[half_key] = true
				if not cards_by_id.has(card_key):
					return &"card_not_in_hand"
				if bool(step.get("ordinary_only", false)) and _selected_half(cards_by_id, value).is_joker():
					return &"invalid_manipulation_choice"
			"half_index":
				if not value is int:
					return &"malformed_manipulation_choice"
				if value < 0 or value > 1:
					return &"invalid_half_index"
				if seen.has(value):
					return &"duplicate_manipulation_target"
				seen[value] = true
			"suit", "context", "rank":
				if not value is int:
					return &"malformed_manipulation_choice"
				if seen.has(value):
					return &"duplicate_manipulation_target"
				seen[value] = true
			_:
				return &"invalid_choice_schema"
		var eligible: Variant = step.get("eligible", [])
		if not eligible is Array:
			return &"invalid_choice_schema"
		if not eligible.is_empty() and value not in eligible:
			return &"invalid_manipulation_choice"
	return &""


static func _has_exact_half_keys(value: Dictionary) -> bool:
	if value.size() != 2:
		return false
	var keys := {}
	for raw_key in value:
		keys[str(raw_key)] = true
	return keys.has("card_id") and keys.has("half_index")


static func _cards_by_id(hand: Array) -> Dictionary:
	var result := {}
	for card in hand:
		result[str(card.card_id)] = card
	return result


static func _selected_card(cards_by_id: Dictionary, card_id: Variant) -> FullCardState:
	return cards_by_id[str(card_id)]


static func _selected_half(cards_by_id: Dictionary, selection: Dictionary) -> HalfCardState:
	return _selected_card(cards_by_id, selection.card_id).half_at(selection.half_index)


static func _set_suit(half: HalfCardState, suit: int) -> void:
	half.apply_effective_face(half.effective_context(), half.effective_rank(), suit)


static func _set_context(half: HalfCardState, context: int) -> void:
	half.apply_effective_face(context, half.effective_rank(), half.effective_suit())


static func _set_rank(half: HalfCardState, rank: int) -> void:
	half.apply_effective_face(half.effective_context(), rank, half.effective_suit())


static func _is_identifier(value: Variant) -> bool:
	return value is String or value is StringName
