extends RefCounted

const Types := preload("res://src/core/common/game_types.gd")
const Kinds := preload("res://src/core/commands/command_kinds.gd")

const STEPS := [
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Welcome to Zeitklus",
		"body": "Be first to win three rounds against Mika in this untimed Round-Win Race. The highest final hand score wins the round.\n\nIn Score Race, be first to reach the match-point target. The round winner earns the gap between the highest and lowest final hand scores. A tie for highest awards no progress.",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Two halves make one card",
		"body": "Each half has a rank (1–10), suit (Mountain, Cloud, or Sea), and context (Rise, Flourish, or Fall). Top-half ranks and suits make your card hand, such as a pair or a flush.",
		"spotlight": &"hand",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "The context clock",
		"body": "The large clock points to the active context and advances each round. You can stage a card if its top half matches an active context. Abilities can reverse the clock or make more contexts active. The small clock shows the suit cycle.",
		"spotlight": &"clock",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "The four piles",
		"body": "At Start, choose which context piles refill your hand. Two halves make one card. The fourth pile holds abilities. Your opening hand is dealt, so you begin in Main 1.",
		"spotlight": &"piles",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "How a round is won",
		"body": "Start → Main 1 → Hand Play → Main 2 → End.\n\nBase score is the sum of top half card ranks. Joker ranks can form patterns and add zero to Base. Multiply base by the card hand, context hand, and field effects to obtain the final score.",
		"spotlight": &"scoring",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "How context hands score",
		"body": (
			"Count both halves of each submitted card, even in inactive contexts. "
			+ "Say 5 cards give you 5 blue and 4 green halves, plus 1 red half. Those halves can match several patterns.\n\n"
			+ "Five Ascent · 5 Rise · ×1.25\n"
			+ "Four Renaissance · 4 Rise + 4 Flourish · ×1.875\n"
			+ "One Full Cycle · 1 Rise + 1 Flourish + 1 Fall · ×1.25\n\n"
			+ "Extra halves are fine. The game picks the highest base multiplier. Here, Four Renaissance gives your Context Hand ×1.875."
		),
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Find your controls",
		"body": "Open Menu for settings or to leave. During the tutorial, Escape opens it when no ability or popup is active. The scroll opens History for public plays, revealed hands, and round scores. Default keys are Space for Ready, A for Abilities, and H for History.",
		"spotlight": &"controls",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Open Rules & Cards",
		"body": "Click the highlighted ? to open Hand Shapes. Browse Context Hands for context patterns and Ability Cards for card effects. Close the reference to continue.",
		"spotlight": &"help", "open_help": true,
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Read your abilities",
		"body": "The Abilities tray highlights playable cards. Use the eye icons for descriptions and drag to reorder. Right-click a card to prime it, then left-click to play it. Some cards ask you to choose targets.",
		"spotlight": &"abilities",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Play a field ability",
		"body": "Rise Ascendancy adds +0.25 to the Field multiplier when Rise has the most halves, including ties.",
		"command": Kinds.PLAY_PUBLIC_ABILITY, "ability": &"rise_ascendancy",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Read an active field",
		"body": "Click the highlighted field effect to read its rules and duration. Close its details to continue.",
		"spotlight": &"field",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_1, "title": "Finish Main Phase 1",
		"body": "The clock points to Rise. The portraits show who is ready.",
		"command": Kinds.SET_READY,
	},
	{
		"round": 1, "phase": Types.Phase.HAND_PLAY, "title": "Turn and sort cards",
		"body": "Right-click to flip. Try the highlighted sort buttons. Context sort turns eligible matches up. Click the same sort again to reverse it. In a regular match, you can also drag cards into place.",
		"spotlight": &"sort",
	},
	{
		"round": 1, "phase": Types.Phase.HAND_PLAY, "title": "Flip a card",
		"body": "Turn the eligible half face up.",
		"flip_card": 1,
	},
	{
		"round": 1, "phase": Types.Phase.HAND_PLAY, "title": "Submit a pair",
		"body": "Matching top ranks make a pair. Watch the live score change as you stage cards. Hover a score factor for its breakdown. In a regular match, click a staged card again to deselect it.",
		"command": Kinds.LOCK_HAND, "hand_size": 2, "opening_cards": [0, 1], "rank": 8,
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_2, "title": "Read the reveal",
		"body": "The four submitted halves are 2 Rise, 1 Flourish, and 1 Fall. They make One Full Cycle, even though only Rise is active. Rise Ascendancy raises your Field multiplier. Use the player buttons to inspect either hand.",
		"spotlight": &"reveal",
	},
	{
		"round": 1, "phase": Types.Phase.MAIN_2, "title": "Close the first round",
		"body": "Main 2 is your last chance to play abilities. Your two unused abilities carry over.",
		"command": Kinds.SET_READY,
	},
	{
		"round": 2, "phase": Types.Phase.START, "title": "Replenish your hand",
		"body": "Flourish is active. Four halves replace the two cards you played. From round two onward, you also draw three abilities.",
		"command": Kinds.SET_READY, "draw": {Types.Context.FLOURISH: 4},
	},
	{
		"round": 2, "phase": Types.Phase.MAIN_1, "title": "Sabotage an opponent",
		"body": "Momentary Lock stops Mika from submitting one random card this round. The play is public and the card stays hidden.",
		"command": Kinds.PLAY_PUBLIC_ABILITY, "ability": &"momentary_lock", "target": &"mika",
	},
	{
		"round": 2, "phase": Types.Phase.MAIN_1, "title": "Move to Hand Play",
		"body": "Manipulation abilities are played during Hand Play.",
		"command": Kinds.SET_READY,
	},
	{
		"round": 2, "phase": Types.Phase.HAND_PLAY, "title": "Change a rank",
		"body": "Mirror Rank subtracts each rank from 11. An 8 becomes a 3. Escape cancels targeting.",
		"command": Kinds.COMMIT_MANIPULATION, "ability": &"mirror_rank", "card": 2,
	},
	{
		"round": 2, "phase": Types.Phase.HAND_PLAY, "title": "Submit three of a kind",
		"body": "Matching tops make three of a kind. All six halves count toward Six Golden Age.",
		"command": Kinds.LOCK_HAND, "hand_size": 3, "opening_cards": [2], "rank": 3,
	},
	{
		"round": 2, "phase": Types.Phase.MAIN_2, "title": "Compare the factors",
		"body": "This hand has a lower Base than your pair. Compare the card hand and context multipliers.",
		"spotlight": &"reveal",
	},
	{
		"round": 2, "phase": Types.Phase.MAIN_2, "title": "Go to End",
		"body": "In End, choose which two of your three abilities to keep.",
		"command": Kinds.SET_READY,
	},
	{
		"round": 2, "phase": Types.Phase.END, "title": "Select 2 cards to keep",
		"body": "Keep two abilities and discard the third. Mika chooses at the same time.",
		"command": Kinds.CHOOSE_ABILITY_DISCARDS,
	},
	{
		"round": 3, "phase": Types.Phase.START, "title": "Draw from two piles",
		"body": "Fall is active. You can draw up to five halves per pile. A Rise half paired with a Fall half helps build a two-context hand.",
		"command": Kinds.SET_READY, "draw": {Types.Context.FALL: 5, Types.Context.RISE: 1},
	},
	{
		"round": 3, "phase": Types.Phase.MAIN_1, "title": "Plan a straight",
		"body": "Try Suit Imprint, then make a straight with a Joker.",
		"command": Kinds.SET_READY,
	},
	{
		"round": 3, "phase": Types.Phase.HAND_PLAY, "title": "Change a suit",
		"body": "The suit clock shows Mountain → Cloud → Sea → Mountain. Ride the Suit Cycle follows it. Suit Imprint lets you pick a suit.",
		"spotlight": &"suit_clock",
		"command": Kinds.COMMIT_MANIPULATION, "ability": &"suit_imprint", "card": 4, "suit": Types.Suit.MOUNTAIN,
	},
	{
		"round": 3, "phase": Types.Phase.HAND_PLAY, "title": "Submit a straight",
		"body": "Ranks 7, 8, 9, and 10 make a straight. Set the Joker’s rank to 9. It completes the straight and adds 0 to Base.",
		"command": Kinds.LOCK_HAND, "hand_size": 4, "opening_cards": [3, 4, 5],
		"straight_ranks": [7, 8, 9, 10], "joker_rank": 9,
	},
	{
		"round": 3, "phase": Types.Phase.MAIN_2, "title": "Choose an ability target",
		"body": "Right-click a Buff/Nerf card. Left-click the same card to target yourself or click an opponent’s portrait to target them. Sabotage uses opponent portraits too.",
	},
	{
		"round": 3, "phase": Types.Phase.MAIN_2, "title": "Buff a revealed hand",
		"body": "Your submitted halves form a two-context hand. Two Context Buff adds +0.5 to your Context Hand multiplier. A matching nerf lowers it.",
		"command": Kinds.PLAY_PUBLIC_ABILITY, "ability": &"two_context_buff", "target": &"host",
	},
	{
		"round": 3, "phase": Types.Phase.MAIN_2, "title": "Review the history",
		"body": "Open the scroll or press H to find your buff under Round 3.",
		"spotlight": &"history",
	},
	{
		"round": 3, "phase": Types.Phase.MAIN_2, "title": "Finish the tutorial",
		"body": "Finalize the round to see your results.",
		"command": Kinds.SET_READY,
	},
]
