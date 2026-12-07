extends "res://tests/test_case.gd"

const GameTypes = preload("res://src/core/common/game_types.gd")
const RandomSource = preload("res://src/core/common/random_source.gd")
const HalfCardState = preload("res://src/core/cards/half_card_state.gd")
const ContextPile = preload("res://src/core/cards/context_pile.gd")
const FullCardState = preload("res://src/core/cards/full_card_state.gd")
const CardFactory = preload("res://src/core/cards/card_factory.gd")


func test_opening_hand_draws_four_of_each_context_in_fixed_pair_shape() -> void:
	var piles := _build_piles(12)
	var hand: Array[FullCardState] = CardFactory.build_opening_hand(piles, RandomSource.new(41))

	assert_eq(hand.size(), 6)
	assert_eq(_half_context_counts(hand), {
		GameTypes.Context.RISE: 4,
		GameTypes.Context.FLOURISH: 4,
		GameTypes.Context.FALL: 4,
	})
	assert_eq(_pair_shape_counts(hand), {
		&"rise_flourish": 2,
		&"rise_fall": 2,
		&"flourish_fall": 2,
	})
	assert_eq(_unique_card_ids(hand), 6)


func test_full_card_exposes_eligible_effective_halves_and_resets_them() -> void:
	var first := HalfCardState.new(&"a", GameTypes.Context.RISE, 1, GameTypes.Suit.MOUNTAIN)
	var second := HalfCardState.new(&"b", GameTypes.Context.FLOURISH, 2, GameTypes.Suit.CLOUD)
	var card := FullCardState.new(&"full:a+b", first, second)

	assert_eq(card.half_at(0), first)
	assert_eq(card.half_at(1), second)
	assert_eq(card.eligible_half_indexes(GameTypes.Context.RISE), PackedInt32Array([0]))
	assert_eq(card.eligible_half_indexes(GameTypes.Context.FALL), PackedInt32Array())
	assert_eq(
		card.eligible_half_indexes_for_contexts(PackedInt32Array([
			GameTypes.Context.RISE, GameTypes.Context.FLOURISH,
		])),
		PackedInt32Array([0, 1])
	)

	second.apply_overrides(GameTypes.Context.RISE, 10, GameTypes.Suit.SEA)
	assert_eq(card.eligible_half_indexes(GameTypes.Context.RISE), PackedInt32Array([0, 1]))

	card.reset_effective()
	assert_eq(second.effective_context(), GameTypes.Context.FLOURISH)
	assert_eq(second.effective_rank(), 2)
	assert_eq(second.effective_suit(), GameTypes.Suit.CLOUD)


func test_replenishment_pairs_one_shuffled_pool_and_can_make_same_context_cards() -> void:
	var found_same_context_pair := false
	for seed_value in range(1, 30):
		var request := {
			GameTypes.Context.RISE: 2,
			GameTypes.Context.FLOURISH: 2,
			GameTypes.Context.FALL: 2,
		}
		var hand: Array[FullCardState] = CardFactory.draw_replenishment(
			_build_piles(6), request, RandomSource.new(seed_value)
		)
		assert_eq(hand.size(), 3)
		assert_eq(_half_context_counts(hand), request)
		assert_eq(_unique_card_ids(hand), 3)
		for card in hand:
			if card.first.effective_context() == card.second.effective_context():
				found_same_context_pair = true
	assert_true(found_same_context_pair, "later replenishment must permit AA/BB/CC pairings")


func test_drawn_joker_starts_in_the_current_context_and_resets_on_redraw() -> void:
	var piles := _build_piles(4)
	var joker := HalfCardState.new(
		&"drawn-joker", GameTypes.Context.FALL, 0, HalfCardState.NO_SUIT, GameTypes.HalfKind.JOKER
	)
	var normal := HalfCardState.new(&"drawn-normal", GameTypes.Context.FALL, 8, GameTypes.Suit.SEA)
	var pile := ContextPile.new(GameTypes.Context.FALL, [joker, normal])
	piles[GameTypes.Context.FALL] = pile
	var request := {GameTypes.Context.FALL: 2}
	var rng := RandomSource.new(122)
	var cards := CardFactory.draw_replenishment(piles, request, rng, Callable(), GameTypes.Context.FLOURISH)
	assert_eq(joker.effective_context(), GameTypes.Context.FLOURISH)
	assert_eq(joker.effective_suit(), GameTypes.Suit.MOUNTAIN)
	assert_eq(joker.effective_rank(), 1)
	joker.set_joker_choice(GameTypes.Context.FALL, GameTypes.Suit.CLOUD, 4)
	cards[0].leave_hand()
	pile.discard(joker)
	pile.discard(normal)
	CardFactory.draw_replenishment(piles, request, rng, Callable(), GameTypes.Context.RISE)
	assert_eq(joker.base_context, GameTypes.Context.FALL)
	assert_eq(joker.effective_context(), GameTypes.Context.RISE)
	assert_eq(joker.effective_suit(), GameTypes.Suit.MOUNTAIN)
	assert_eq(joker.effective_rank(), 1)


func test_card_ids_are_stable_for_the_same_seed_and_unique_within_a_draw() -> void:
	var request := {
		GameTypes.Context.RISE: 3,
		GameTypes.Context.FLOURISH: 2,
		GameTypes.Context.FALL: 1,
	}
	var first: Array[FullCardState] = CardFactory.draw_replenishment(
		_build_piles(6), request, RandomSource.new(998)
	)
	var second: Array[FullCardState] = CardFactory.draw_replenishment(
		_build_piles(6), request, RandomSource.new(998)
	)

	assert_eq(_card_ids(first), _card_ids(second))
	assert_eq(_unique_card_ids(first), first.size())


func test_complete_request_preserves_choices_and_fills_only_missing_slots() -> void:
	var result := CardFactory.complete_request(
		{GameTypes.Context.RISE: 3, GameTypes.Context.FALL: 1},
		8,
		RandomSource.new(72)
	)

	assert_true(result.ok)
	assert_eq(result.error, &"")
	assert_eq(result.request[GameTypes.Context.RISE], 3)
	assert_eq(result.request[GameTypes.Context.FALL], 1)
	assert_eq(_request_total(result.request), 8)
	for count in result.request.values():
		assert_true(count >= 0 and count <= 5)


func test_complete_request_reports_stable_validation_errors() -> void:
	_assert_request_error({GameTypes.Context.RISE: 1}, 3, &"odd_needed_half_count")
	_assert_request_error({GameTypes.Context.RISE: 3}, 2, &"request_exceeds_needed_halves")
	_assert_request_error({GameTypes.Context.RISE: -1}, 2, &"negative_context_count")
	_assert_request_error({GameTypes.Context.RISE: 6}, 6, &"context_count_exceeds_cap")
	_assert_request_error({99: 2}, 2, &"unknown_context")


func test_replenishment_rejects_invalid_or_incomplete_requests_before_drawing() -> void:
	var piles := _build_piles(6)
	var invalid := {GameTypes.Context.RISE: 2, GameTypes.Context.FLOURISH: 1}

	var cards: Array[FullCardState] = CardFactory.draw_replenishment(
		piles, invalid, RandomSource.new(12)
	)

	assert_eq(cards.size(), 0)
	assert_eq(piles[GameTypes.Context.RISE].draw_count(), 6)
	assert_eq(piles[GameTypes.Context.FLOURISH].draw_count(), 6)
	assert_eq(piles[GameTypes.Context.FALL].draw_count(), 6)


func _assert_request_error(partial: Dictionary, needed_halves: int, expected: StringName) -> void:
	var result := CardFactory.complete_request(partial, needed_halves, RandomSource.new(1))
	assert_false(result.ok)
	assert_eq(result.error, expected)
	assert_eq(result.request, {})


func _build_piles(cards_per_context: int) -> Dictionary:
	var piles := {}
	for context in range(GameTypes.Context.RISE, GameTypes.Context.FALL + 1):
		var cards: Array[HalfCardState] = []
		for index in range(cards_per_context):
			var rank := (index % 10) + 1
			var suit := index % 3
			var copy_id := StringName("%d-%02d" % [context, index])
			cards.append(HalfCardState.new(copy_id, context, rank, suit))
		piles[context] = ContextPile.new(context, cards)
	return piles


func _half_context_counts(hand: Array[FullCardState]) -> Dictionary:
	var counts := {
		GameTypes.Context.RISE: 0,
		GameTypes.Context.FLOURISH: 0,
		GameTypes.Context.FALL: 0,
	}
	for card in hand:
		counts[card.first.effective_context()] += 1
		counts[card.second.effective_context()] += 1
	return counts


func _pair_shape_counts(hand: Array[FullCardState]) -> Dictionary:
	var counts := {
		&"rise_flourish": 0,
		&"rise_fall": 0,
		&"flourish_fall": 0,
	}
	var names := {0: "rise", 1: "flourish", 2: "fall"}
	for card in hand:
		var contexts := [card.first.base_context, card.second.base_context]
		contexts.sort()
		var key := StringName("%s_%s" % [names[contexts[0]], names[contexts[1]]])
		counts[key] += 1
	return counts


func _card_ids(hand: Array[FullCardState]) -> Array[StringName]:
	var result: Array[StringName] = []
	for card in hand:
		result.append(card.card_id)
	return result


func _unique_card_ids(hand: Array[FullCardState]) -> int:
	var identifiers := {}
	for card in hand:
		identifiers[card.card_id] = true
	return identifiers.size()


func _request_total(request: Dictionary) -> int:
	var total := 0
	for count in request.values():
		total += count
	return total
