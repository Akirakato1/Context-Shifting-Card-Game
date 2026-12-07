class_name CardWidget
extends PanelContainer

signal primary_clicked(card_id: StringName)
signal orientation_requested(card_id: StringName)
signal half_choice_requested(card_id: StringName, half_index: int)
signal half_target_requested(card_id: StringName, half_index: int)
signal joker_choice_changed(card_id: StringName, half_index: int, context: int, suit: int, rank: int)
signal reorder_requested(card_id: StringName, delta: int)
signal card_hovered
signal interaction_rejected

const HalfCard = preload("res://src/core/cards/half_card_state.gd")
const GameTypes = preload("res://src/core/common/game_types.gd")
const GameIcons = preload("res://src/view/common/game_icons.gd")
const RANK_INK := preload("res://src/view/match/rank_ink.tres")
const JOKER_RANK_INK := preload("res://src/view/match/joker_rank_ink.tres")
const HOVER_AURA := preload("res://src/view/match/hover_card_aura.tres")
const PRIMED_AURA := preload("res://src/view/match/primed_card_aura.tres")
const JOKER_MIMIC := preload("res://src/view/match/joker_mimic.tres")
const HalfHit := preload("res://src/view/match/card_half_hit.gd")
const CARD_ART_REGION := Rect2(130, 130, 1740, 2610)
const DIVIDER_ART := preload("res://assets/artwork/card/card_divider.png")
const BACK_ART := preload("res://assets/artwork/card/card_back.png")
const CONTEXT_ART := {
	GameTypes.Context.RISE: preload("res://assets/artwork/card/card_half_context_rise.png"),
	GameTypes.Context.FLOURISH: preload("res://assets/artwork/card/card_half_context_flourish.png"),
	GameTypes.Context.FALL: preload("res://assets/artwork/card/card_half_context_fall.png"),
}
const JOKER_NEUTRAL_ART := preload("res://assets/artwork/card/card_joker_white.png")
const JOKER_CONTEXT_ART := {
	GameTypes.Context.RISE: preload("res://assets/artwork/card/card_joker_blue.png"),
	GameTypes.Context.FLOURISH: preload("res://assets/artwork/card/card_joker_green.png"),
	GameTypes.Context.FALL: preload("res://assets/artwork/card/card_joker_red.png"),
}

static var _resting_shadow := _card_shadow(5, 4.0, 0.64)
static var _staged_shadow := _card_shadow(7, 12.0, 0.48)
static var _top_half_outline := PackedVector2Array()
static var _bottom_half_outline := PackedVector2Array()

## Optional transparent 2:3 frame over the front of the card.
@export var frame_art: Texture2D
## Optional replacement frame while the card is staged for submission.
@export var selected_frame_art: Texture2D
## Suit artwork in Mountain, Cloud, and Sea order.
@export var suit_icons: Array[Texture2D]

var card_id := ""
var active_half_index := -1
var face_down := false
var _sabotage_highlight := false
var interaction_disabled := false
var orientation_flipped := false
var targeting_eligible := false
var targeting_selected := false
var targeting_kind: StringName = &""
var targeting_half_eligible: Array[bool] = [false, false]
var targeting_half_selected: Array[bool] = [false, false]
var _card: Dictionary = {}
var _staged := false
var _select_in_place := false
var _flip_enabled := false
var _shown_joker_contexts := [-1, -1]
var _first_debug_text := ""
var _second_debug_text := ""
var _drag_hand: Control
var _left_click_pending := false
var _hover_enabled := false
var _hovered := false

@onready var _artwork: Control = $Artwork
@onready var _shadow: Panel = $Shadow
@onready var _top_art: TextureRect = $Artwork/TopHalf
@onready var _bottom_art: TextureRect = $Artwork/BottomHalf
@onready var _art_divider: TextureRect = $Artwork/Divider
@onready var _back: TextureRect = $Back
@onready var _frame: TextureRect = $Frame
@onready var _face: Control = $Face
@onready var _first_hit: HalfHit = $Face/FirstHit
@onready var _second_hit: HalfHit = $Face/SecondHit
@onready var _first: TextureRect = $Face/First
@onready var _first_rank_art: HBoxContainer = $Face/FirstRankArt
@onready var _second: TextureRect = $Face/Second
@onready var _second_rank_art: HBoxContainer = $Face/SecondRankArt
@onready var _first_choices: VBoxContainer = $Face/FirstChoices
@onready var _first_context: HBoxContainer = $Face/FirstChoices/Context
@onready var _first_suit: HBoxContainer = $Face/FirstChoices/SuitAndRank/Suit
@onready var _first_rank: OptionButton = $Face/FirstChoices/SuitAndRank/Rank
@onready var _second_choices: VBoxContainer = $Face/SecondChoices
@onready var _second_context: HBoxContainer = $Face/SecondChoices/Context
@onready var _second_suit: HBoxContainer = $Face/SecondChoices/SuitAndRank/Suit
@onready var _second_rank: OptionButton = $Face/SecondChoices/SuitAndRank/Rank
@onready var _order_controls: HBoxContainer = $Face/OrderControls
@onready var _move_left: Button = $Face/OrderControls/MoveLeft
@onready var _move_right: Button = $Face/OrderControls/MoveRight
@onready var _aura: Node2D = $Aura


func _ready() -> void:
	_art_divider.texture = _artwork_region(DIVIDER_ART)
	_back.texture = _artwork_region(BACK_ART)
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	_first_rank.gui_input.connect(_on_flip_input)
	_second_rank.gui_input.connect(_on_flip_input)
	_aura.draw.connect(_draw_aura)
	resized.connect(_aura.queue_redraw)


func render(
	card: Dictionary,
	active_context: int = -1,
	hidden: bool = false,
	view_state: Dictionary = {}
) -> void:
	_card = card.duplicate(true)
	card_id = str(card.get("card_id", ""))
	face_down = hidden
	_hover_enabled = not hidden and bool(view_state.get("hover_enabled", false))
	if not _hover_enabled:
		_hovered = false
	_aura.queue_redraw()
	interaction_disabled = bool(view_state.get("interaction_disabled", hidden))
	_flip_enabled = bool(view_state.get("flip_enabled", not interaction_disabled))
	orientation_flipped = bool(view_state.get("orientation_flipped", false))
	_staged = bool(view_state.get("staged", false))
	_shadow.visible = bool(view_state.get("table_shadow", false))
	if _shadow.visible:
		_shadow.add_theme_stylebox_override("panel", _staged_shadow if _staged else _resting_shadow)
	_select_in_place = bool(view_state.get("select_in_place", false))
	_drag_hand = view_state.get("drag_hand") as Control
	_left_click_pending = false
	for label in [_first, _second]:
		if _select_in_place:
			label.add_theme_font_size_override("font_size", 23)
		else:
			label.remove_theme_font_size_override("font_size")
	targeting_eligible = bool(view_state.get("targeting_eligible", false))
	targeting_selected = bool(view_state.get("targeting_selected", false))
	targeting_kind = StringName(view_state.get("targeting_kind", ""))
	targeting_half_eligible.assign(view_state.get(
		"targeting_half_eligible", [false, false]
	))
	targeting_half_selected.assign(view_state.get(
		"targeting_half_selected", [false, false]
	))
	_update_cursor(bool(view_state.get("display_only", false)))
	_order_controls.visible = bool(view_state.get("reorder_enabled", false)) and not hidden
	_move_left.disabled = interaction_disabled
	_move_right.disabled = interaction_disabled
	_back.visible = hidden
	_face.visible = not hidden
	_artwork.visible = not hidden
	var submission_locked := not hidden and bool(card.get("submission_locked", false))
	$Face/SubmissionLock.visible = submission_locked
	_update_status_accessibility()
	var staged_in_place := _select_in_place and _staged
	_frame.texture = selected_frame_art if staged_in_place and selected_frame_art != null else frame_art
	_frame.visible = not hidden and _frame.texture != null
	_first_choices.visible = false
	_second_choices.visible = false
	active_half_index = -1
	if targeting_selected:
		modulate = Color.WHITE
	elif targeting_eligible:
		modulate = Color("77e8ff")
	elif interaction_disabled and not hidden and not bool(view_state.get("display_only", false)):
		modulate = Color("8290a0")
	else:
		modulate = Color.WHITE
	if hidden:
		return
	var first: Dictionary = _card.get("first", {})
	var second: Dictionary = _card.get("second", {})
	var active_contexts: Array = view_state.get("active_contexts", [])
	if active_contexts.is_empty() and active_context >= 0:
		active_contexts = [active_context]
	var resolved_halves: Array = card.get("halves", [])
	if resolved_halves.size() >= 2:
		first = _resolved_half(resolved_halves[0])
		second = _resolved_half(resolved_halves[1])
		if not view_state.has("orientation_flipped"):
			orientation_flipped = int(card.get("selected_half_index", 0)) == 1
	_apply_joker_choices(first, second, view_state.get("joker_choices", []))
	if resolved_halves.size() < 2 and not active_contexts.is_empty():
		var primary_context := active_context if active_context in active_contexts else int(active_contexts[0])
		_apply_default_joker_context(first, primary_context, active_contexts)
		_apply_default_joker_context(second, primary_context, active_contexts)
	_first_debug_text = _half_text(first)
	_second_debug_text = _half_text(second)
	_render_rank_art(_first_rank_art, _half_rank(first))
	_render_rank_art(_second_rank_art, _half_rank(second))
	if card.has("selected_half_index"):
		active_half_index = int(card["selected_half_index"])
	elif view_state.has("selected_half_index"):
		active_half_index = int(view_state["selected_half_index"])
	elif _half_matches_contexts(first, active_contexts):
		active_half_index = 0
	elif _half_matches_contexts(second, active_contexts):
		active_half_index = 1
	var edit_jokers := bool(view_state.get("joker_editable", _staged and not interaction_disabled))
	var wait_for_host := bool(view_state.get("joker_edit_pending", false))
	if edit_jokers:
		var all_contexts := GameTypes.Context.values()
		_render_joker_selectors(first, 0, all_contexts if orientation_flipped else active_contexts, wait_for_host)
		_render_joker_selectors(second, 1, active_contexts if orientation_flipped else all_contexts, wait_for_host)
	_render_suit(_first, first)
	_render_suit(_second, second)
	_apply_orientation(first, second)
	_apply_context_art(first, second)
	_apply_active_style()
	_apply_half_targeting_style()


func _update_cursor(display_only: bool) -> void:
	var pointer := Control.CURSOR_ARROW
	if not face_down:
		if targeting_eligible or targeting_half_eligible.has(true):
			pointer = Control.CURSOR_CROSS
		elif _drag_hand != null or _flip_enabled or not interaction_disabled:
			pointer = Control.CURSOR_POINTING_HAND
		elif not targeting_kind.is_empty() or (_hover_enabled and not display_only):
			pointer = Control.CURSOR_FORBIDDEN
	mouse_default_cursor_shape = pointer
	for half_index in 2:
		var area := _first_hit if half_index == 0 else _second_hit
		area.mouse_default_cursor_shape = pointer
		if targeting_kind == &"half_card" and not targeting_half_eligible[half_index]:
			area.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN


func _gui_input(event: InputEvent) -> void:
	if _drag_hand != null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var select_on_release := _left_click_pending and not event.is_pressed()
		_left_click_pending = event.is_pressed()
		accept_event()
		if select_on_release and Rect2(Vector2.ZERO, size).has_point(event.position):
			if interaction_disabled:
				_reject_pointer_action()
			else:
				primary_clicked.emit(StringName(card_id))
		return
	if face_down:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_on_flip_input(event)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if interaction_disabled or targeting_kind == &"half_card":
				_reject_pointer_action()
				return
			primary_clicked.emit(StringName(card_id))
			accept_event()


func _on_flip_input(event: InputEvent) -> void:
	if face_down or not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_RIGHT:
		return
	if not _flip_enabled:
		_reject_pointer_action()
		return
	# The flip replaces the card widget synchronously, so consume the click first.
	accept_event()
	orientation_requested.emit(StringName(card_id))


func _reject_pointer_action() -> void:
	if _hover_enabled:
		interaction_rejected.emit()
		accept_event()


func _on_mouse_entered() -> void:
	if not _hover_enabled or _hovered:
		return
	_hovered = true
	_aura.queue_redraw()
	card_hovered.emit()


func _on_mouse_exited() -> void:
	if _hovered:
		_hovered = false
		_aura.queue_redraw()


func set_sabotage_highlight(enabled: bool) -> void:
	if _sabotage_highlight == enabled:
		return
	_sabotage_highlight = enabled
	_update_status_accessibility()
	_aura.queue_redraw()


func _update_status_accessibility() -> void:
	accessibility_description = ""
	if not face_down:
		if bool(_card.get("submission_locked", false)):
			accessibility_description = "Locked for submission this round"
		elif _sabotage_highlight:
			accessibility_description = "Recently sabotaged"


func _draw_aura() -> void:
	if _hovered:
		_aura.draw_style_box(HOVER_AURA, Rect2(Vector2.ZERO, size))
	if targeting_selected or (_select_in_place and _staged and not face_down and selected_frame_art == null):
		_aura.draw_style_box(PRIMED_AURA, Rect2(Vector2.ZERO, size))
	if targeting_kind == &"half_card" and not face_down:
		for index in range(2):
			if targeting_half_selected[index]:
				var area := _first_hit if index == 0 else _second_hit
				_draw_half_aura(area.hit_polygon)
	if _sabotage_highlight and not face_down:
		var accent := Color("ff9a87")
		_aura.draw_rect(Rect2(Vector2(2, 2), size - Vector2(4, 4)), accent, false, 3.0, true)
		var font := ThemeDB.fallback_font
		var text := "SABOTAGED"
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		var baseline := Vector2((size.x - width) * 0.5, size.y * 0.62)
		_aura.draw_string_outline(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 6, Color("261416"))
		_aura.draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, accent)


func _draw_half_aura(outline: PackedVector2Array) -> void:
	var points := PackedVector2Array()
	for point in outline:
		points.append(point * size)
	points.append(points[0])
	var width: float = PRIMED_AURA.border_width_top
	var glow: Color = PRIMED_AURA.shadow_color
	glow.a /= PRIMED_AURA.shadow_size
	for spread in range(PRIMED_AURA.shadow_size, 0, -1):
		_aura.draw_polyline(points, glow, width + 2.0 * spread, true)
	_aura.draw_polyline(points, PRIMED_AURA.border_color, width, true)


func _get_drag_data(at_position: Vector2) -> Variant:
	if _drag_hand == null or not _left_click_pending:
		return null
	_left_click_pending = false
	var drag_preview := Control.new()
	var card_preview := duplicate(0) as Control
	drag_preview.add_child(card_preview)
	card_preview.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	card_preview.size = size
	card_preview.scale = get_global_transform().get_scale()
	card_preview.position = -at_position * card_preview.scale
	set_drag_preview(drag_preview)
	return {"hand": _drag_hand, "card_id": StringName(card_id)}


func first_face_text() -> String:
	return _first_debug_text


static func _card_shadow(blur: int, offset: float, opacity: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.draw_center = false
	style.set_corner_radius_all(20)
	style.shadow_size = blur
	style.shadow_offset = Vector2(0.0, offset)
	style.shadow_color = Color(0.10, 0.055, 0.04, opacity)
	return style


func second_face_text() -> String:
	return _second_debug_text


func joker_prompts_visible() -> bool:
	return _first_choices.visible or _second_choices.visible


func _half_text(half: Dictionary) -> String:
	if int(half.get("kind", 0)) == 1:
		return "JOKER  %d  ANY" % _half_rank(half)
	var context := int(half.get("effective_context", half.get("base_context", 0)))
	var rank := int(half.get("effective_rank", half.get("rank", half.get("base_rank", 0))))
	var suit := int(half.get("effective_suit", half.get("suit", half.get("base_suit", 0))))
	return "%s  %d  %s" % [GameTypes.context_name(context), rank, GameTypes.suit_name(suit)]


func _shown_suit(half: Dictionary) -> int:
	if int(half.get("kind", 0)) == GameTypes.HalfKind.JOKER and int(half.get("effective_suit", -1)) < 0:
		return int(half.get("joker_suit", HalfCard.DEFAULT_JOKER_SUIT))
	return int(half.get("joker_suit", half.get("effective_suit", half.get("suit", half.get("base_suit", -1)))))


func _shown_context(half: Dictionary, joker_fallback: int = HalfCard.DEFAULT_JOKER_CONTEXT) -> int:
	if int(half.get("kind", 0)) != GameTypes.HalfKind.JOKER:
		return int(half.get("effective_context", half.get("base_context", -1)))
	var contexts := GameTypes.Context.values()
	var chosen_context := int(half.get("joker_context", -1))
	if chosen_context in contexts:
		return chosen_context
	var effective_context := int(half.get("effective_context", -1))
	return effective_context if effective_context in contexts else joker_fallback


func _render_suit(icon: TextureRect, half: Dictionary) -> void:
	var suit := _shown_suit(half)
	icon.texture = suit_icons[suit] if suit >= 0 and suit < suit_icons.size() else null
	icon.accessibility_name = GameTypes.suit_name(suit) if icon.texture != null else ""
	var icon_width := 29.0 if _select_in_place else 18.0
	if int(half.get("kind", 0)) == GameTypes.HalfKind.JOKER:
		icon_width = 21.0 if _select_in_place else 14.0
	icon.custom_minimum_size = Vector2.ONE * icon_width if icon.texture != null else Vector2.ZERO


func _half_rank(half: Dictionary) -> int:
	if int(half.get("kind", 0)) == GameTypes.HalfKind.JOKER and int(half.get("effective_suit", -1)) < 0:
		return int(half.get("joker_rank", HalfCard.DEFAULT_JOKER_RANK))
	return int(half.get("joker_rank", half.get("effective_rank", half.get("rank", half.get("base_rank", 0)))))


func _render_rank_art(container: HBoxContainer, rank: int) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	var digits := str(clampi(rank, 0, 10))
	container.accessibility_name = "Rank %d" % rank
	for digit in digits:
		var texture_rect := TextureRect.new()
		texture_rect.name = "Digit%s" % digit
		if rank == 0:
			texture_rect.custom_minimum_size = Vector2(19, 25) if _select_in_place else Vector2(13, 17)
		else:
			texture_rect.custom_minimum_size = Vector2(30, 42) if _select_in_place else Vector2(18, 24)
		texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_rect.material = JOKER_RANK_INK if rank == 0 else RANK_INK
		texture_rect.texture = load("res://assets/artwork/card_number/png/card_number_%s.png" % digit)
		container.add_child(texture_rect)


func _half_matches_contexts(half: Dictionary, active_contexts: Array) -> bool:
	return (
		int(half.get("kind", 0)) == 1
		or int(half.get("effective_context", half.get("base_context", -1))) in active_contexts
	)


func _resolved_half(half: Dictionary) -> Dictionary:
	return {
		"effective_context": half.get("context", -1),
		"effective_rank": half.get("rank", 0),
		"effective_suit": half.get("suit", -1),
		"kind": 1 if bool(half.get("joker", false)) else 0,
	}


func _apply_context_art(first: Dictionary, second: Dictionary) -> void:
	_render_half_art(_top_art, second if orientation_flipped else first)
	_render_half_art(_bottom_art, first if orientation_flipped else second)


func _render_half_art(layer: TextureRect, half: Dictionary) -> void:
	var context := _shown_context(half)
	var is_joker := int(half.get("kind", 0)) == GameTypes.HalfKind.JOKER
	var mimicking := is_joker and _shown_suit(half) >= 0
	var texture: Texture2D = CONTEXT_ART.get(context)
	if is_joker:
		texture = JOKER_CONTEXT_ART.get(context, JOKER_NEUTRAL_ART) if mimicking else JOKER_NEUTRAL_ART
	layer.texture = _artwork_region(texture) if texture != null else null
	layer.material = JOKER_MIMIC if mimicking else null


func _artwork_region(texture: Texture2D) -> AtlasTexture:
	# The layers share the same export canvas, with transparent padding around the card.
	var cropped := AtlasTexture.new()
	cropped.atlas = texture
	cropped.region = CARD_ART_REGION
	cropped.filter_clip = true
	return cropped


func _apply_active_style() -> void:
	var normal := Color("c4cfdb")
	var active := Color("ffd166")
	_first.modulate = active if active_half_index == 0 else normal
	_second.modulate = active if active_half_index == 1 else normal


func _apply_half_targeting_style() -> void:
	if targeting_kind != &"half_card":
		return
	for index in range(2):
		var icon := _first if index == 0 else _second
		if targeting_half_selected[index]:
			icon.modulate = Color("ffd45a")
		elif targeting_half_eligible[index]:
			icon.modulate = Color("77e8ff")
		else:
			icon.modulate = Color("46505d")


func _apply_joker_choices(first: Dictionary, second: Dictionary, choices: Array) -> void:
	for raw_choice in choices:
		if not raw_choice is Dictionary:
			continue
		var half_index := int(raw_choice.get("half_index", -1))
		if half_index not in [0, 1]:
			continue
		var half := first if half_index == 0 else second
		if int(half.get("kind", 0)) == GameTypes.HalfKind.JOKER:
			half["joker_context"] = int(raw_choice.get("context", 0))
			half["joker_suit"] = int(raw_choice.get("suit", 0))
			half["joker_rank"] = int(raw_choice.get("rank", _half_rank(half)))


func _apply_default_joker_context(half: Dictionary, primary: int, active_contexts: Array) -> void:
	if (
		int(half.get("kind", 0)) == GameTypes.HalfKind.JOKER and not half.has("joker_suit")
		and _shown_context(half, -1) not in active_contexts
	):
		half["joker_context"] = primary


func _render_joker_selectors(
	half: Dictionary, half_index: int, allowed_contexts: Array, disabled: bool
) -> void:
	if int(half.get("kind", 0)) != GameTypes.HalfKind.JOKER:
		return
	var choices := _first_choices if half_index == 0 else _second_choices
	var context := _first_context if half_index == 0 else _second_context
	var suit := _first_suit if half_index == 0 else _second_suit
	var rank := _first_rank if half_index == 0 else _second_rank
	if rank.item_count == 0:
		_populate_joker_icons(context, GameIcons.CONTEXT_NAMES, GameIcons.context, half_index, &"context")
		_populate_joker_icons(suit, GameIcons.SUIT_NAMES, GameIcons.suit, half_index, &"suit")
		rank.add_item("No rank")
		for value in range(1, 11):
			rank.add_item(str(value))
		rank.item_selected.connect(_on_joker_choice_input.bind(half_index, &"rank"))
		rank.accessibility_name = "Joker rank"
		rank.accessibility_description = "Counts toward hand shapes"
	choices.show()
	var chosen_suit := _shown_suit(half)
	var chosen_context := _shown_context(half)
	_shown_joker_contexts[half_index] = chosen_context
	var editable := not disabled and not allowed_contexts.is_empty()
	_render_joker_icons(context, chosen_context, allowed_contexts, editable)
	_render_joker_icons(suit, chosen_suit, GameTypes.Suit.values(), editable)
	var chosen_rank := _half_rank(half)
	rank.select(chosen_rank)
	rank.text = "Rank" if chosen_rank == 0 else str(chosen_rank)
	rank.disabled = not editable


func _populate_joker_icons(
	row: HBoxContainer, names: Array, icon_for: Callable, half_index: int, field: StringName
) -> void:
	var group := ButtonGroup.new()
	for index in names.size():
		var button := Button.new()
		button.name = names[index]
		button.accessibility_name = names[index]
		button.icon = icon_for.call(index)
		button.expand_icon = true
		button.flat = true
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.custom_minimum_size = Vector2(26, 26)
		button.add_theme_constant_override("icon_max_width", 22)
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.toggle_mode = true
		button.button_group = group
		button.gui_input.connect(_on_flip_input)
		button.pressed.connect(_on_joker_choice_input.bind(index, half_index, field))
		row.add_child(button)


func _render_joker_icons(row: HBoxContainer, selected: int, allowed: Array, editable: bool) -> void:
	var selected_available := selected in allowed
	for value in row.get_child_count():
		var button: Button = row.get_child(value)
		var available := value in allowed
		button.disabled = not editable or not available
		button.set_pressed_no_signal(value == selected)
		if button.disabled:
			button.self_modulate.a = 0.68 if value == selected else 0.32
		else:
			button.self_modulate.a = 1.0 if not selected_available or value == selected else 0.50


func _apply_orientation(first: Dictionary, second: Dictionary) -> void:
	_place_half(_first_rank_art, _first, _first_choices, _first_hit, not orientation_flipped,
		int(first.get("kind", 0)) == GameTypes.HalfKind.JOKER)
	_place_half(_second_rank_art, _second, _second_choices, _second_hit, orientation_flipped,
		int(second.get("kind", 0)) == GameTypes.HalfKind.JOKER)


func _place_half(
	rank_art: Control, suit: TextureRect, choices: Control, hit_area: HalfHit, is_top: bool, is_joker: bool
) -> void:
	var rank_size := rank_art.get_combined_minimum_size()
	var suit_size := suit.get_combined_minimum_size()
	var row_height := maxf(rank_size.y, suit_size.y)
	var inset := 12.0 if _select_in_place else 9.0
	var vertical_inset := 4.0 if is_joker else inset
	var gap := 5.0
	var preset := Control.PRESET_TOP_LEFT if is_top else Control.PRESET_BOTTOM_RIGHT
	var row_y := vertical_inset if is_top else -vertical_inset - row_height
	var rank_x := inset if is_top else -inset - rank_size.x
	var suit_x := rank_x + rank_size.x + gap if is_top else rank_x - gap - suit_size.x
	_place_corner_mark(rank_art, preset, Rect2(rank_x, row_y, rank_size.x, row_height))
	_place_corner_mark(suit, preset, Rect2(suit_x, row_y, suit_size.x, row_height))
	var choice_edge := 0.29 if is_top else 0.70
	choices.anchor_top = choice_edge
	choices.anchor_bottom = choice_edge
	choices.offset_top = -28.0
	choices.offset_bottom = 28.0
	if targeting_kind == &"half_card":
		_load_half_outlines()
		hit_area.anchor_top = 0.0
		hit_area.anchor_bottom = 1.0
		hit_area.hit_polygon = _top_half_outline if is_top else _bottom_half_outline
		# BottomHalf is drawn over TopHalf where their art overlaps under the divider.
		hit_area.foreground_polygon = _bottom_half_outline if is_top else PackedVector2Array()
	else:
		hit_area.anchor_top = 0.0 if is_top else 0.5
		hit_area.anchor_bottom = 0.5 if is_top else 1.0
		hit_area.hit_polygon = PackedVector2Array()
		hit_area.foreground_polygon = PackedVector2Array()


static func _load_half_outlines() -> void:
	if not _top_half_outline.is_empty():
		return
	# All face textures share this cut. Trace the cropped alpha and mirror it as BottomHalf does.
	var source: Texture2D = CONTEXT_ART[GameTypes.Context.RISE]
	var crop := source.get_image().get_region(Rect2i(CARD_ART_REGION))
	var mask := BitMap.new()
	mask.create_from_image_alpha(crop, 0.5)
	var contours := mask.opaque_to_polygons(Rect2i(Vector2i.ZERO, crop.get_size()))
	var art_size := Vector2(crop.get_size())
	for point in contours[0]:
		var normalized := point / art_size
		_top_half_outline.append(normalized)
		_bottom_half_outline.append(Vector2.ONE - normalized)


func _place_corner_mark(mark: Control, preset: int, rect: Rect2) -> void:
	# Anchor the two marks together without rotating their artwork.
	mark.set_anchors_preset(preset, true)
	mark.offset_left = rect.position.x
	mark.offset_top = rect.position.y
	mark.offset_right = rect.end.x
	mark.offset_bottom = rect.end.y


func _on_joker_choice_input(value: int, half_index: int, field: StringName) -> void:
	var context_row := _first_context if half_index == 0 else _second_context
	var suit_row := _first_suit if half_index == 0 else _second_suit
	var rank_menu := _first_rank if half_index == 0 else _second_rank
	var context := value if field == &"context" else _selected_joker_icon(context_row, _shown_joker_contexts[half_index])
	var suit := value if field == &"suit" else _selected_joker_icon(suit_row, GameTypes.Suit.MOUNTAIN)
	var rank := value if field == &"rank" else rank_menu.selected
	joker_choice_changed.emit(StringName(card_id), half_index, context, suit, rank)


func _selected_joker_icon(row: HBoxContainer, fallback: int) -> int:
	for index in row.get_child_count():
		if row.get_child(index).button_pressed:
			return index
	return fallback


func joker_choice_button(half_index: int, field: StringName, value: int) -> Button:
	var row := _first_context if half_index == 0 else _second_context
	if field == &"suit":
		row = _first_suit if half_index == 0 else _second_suit
	return row.get_child(value) as Button if value >= 0 and value < row.get_child_count() else null


func joker_rank_picker(half_index: int) -> OptionButton:
	return _first_rank if half_index == 0 else _second_rank


func _on_move_left_pressed() -> void:
	if not interaction_disabled:
		reorder_requested.emit(StringName(card_id), -1)


func _on_move_right_pressed() -> void:
	if not interaction_disabled:
		reorder_requested.emit(StringName(card_id), 1)


func _on_first_gui_input(event: InputEvent) -> void:
	_handle_half_gui_input(event, 0)


func _on_second_gui_input(event: InputEvent) -> void:
	_handle_half_gui_input(event, 1)


func _handle_half_gui_input(event: InputEvent, half_index: int) -> void:
	if interaction_disabled or face_down or _drag_hand != null:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if targeting_kind == &"half_card":
			if targeting_half_eligible[half_index]:
				half_target_requested.emit(StringName(card_id), half_index)
			else:
				_reject_pointer_action()
		elif targeting_kind in [&"full_card", &"card"]:
			primary_clicked.emit(StringName(card_id))
		elif _staged and not _select_in_place:
			half_choice_requested.emit(StringName(card_id), half_index)
		else:
			primary_clicked.emit(StringName(card_id))
		accept_event()
