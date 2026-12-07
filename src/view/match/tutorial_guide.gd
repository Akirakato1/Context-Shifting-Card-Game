extends PanelContainer

const Types := preload("res://src/core/common/game_types.gd")
const Kinds := preload("res://src/core/commands/command_kinds.gd")
const Icons := preload("res://src/view/common/game_icons.gd")
const FocusShader := preload("res://src/view/match/ability_focus.gdshader")
const MAX_REGIONS := 8
const HISTORY_GAP := 16.0

var _lesson: Dictionary = {}
var _regions: Array[Rect2] = []
var _rendered_regions := PackedVector4Array()
var _material := ShaderMaterial.new()
var _current_instruction := ""
var _click_targets: Dictionary[Control, int] = {}
var _click_areas: Array[Control] = []
var _scroll_areas: Array[Control] = []
var _allowed_presses: Dictionary[int, bool] = {}
var _rank_picker: OptionButton
var _rank_index := -1
var _guided_rank_picker: OptionButton
var _guided_rank_index := -1

@onready var _table := get_parent()
@onready var _controls: PhaseControls = $"../PhaseControls"
@onready var _abilities: AbilityPanel = $"../AbilityPanel"
@onready var _targeting: TargetingOverlay = $"../TargetingOverlay"
@onready var _spotlight: ColorRect = $"../TutorialSpotlight"
@onready var _round_reveal = $"../RoundReveal"
@onready var _bottom_seat: PlayerSeat = $"../TableLayer/BottomSeat"
@onready var _body: RichTextLabel = $Margin/Content/Body
@onready var _action: RichTextLabel = $Margin/Content/Action
@onready var _next: Button = $Margin/Content/Next
@onready var _live_score: Control = $"../PhaseControls/HandPlayControls/Preview"
@onready var _history_drawer: PanelContainer = $"../AbilityHistory/Drawer"
@onready var _history_layer := _history_drawer.z_index
@onready var _resting_position := position


func _ready() -> void:
	_material.shader = FocusShader
	_material.set_shader_parameter("dim_strength", 0.78)
	_spotlight.material = _material
	minimum_size_changed.connect(_fit_content_height, CONNECT_DEFERRED)


func _fit_content_height() -> void:
	size.y = get_combined_minimum_size().y


func render_lesson(lesson: Dictionary) -> void:
	if lesson == _lesson:
		return
	_lesson = lesson
	if _lesson.is_empty():
		hide()
		_spotlight.hide()
		_position_for_history()
		return
	$Margin/Content/Progress.text = "TUTORIAL  ·  %d / %d" % [_lesson.step, _lesson.total]
	$Margin/Content/Title.text = _lesson.title
	Icons.write(_body, _lesson.body, HORIZONTAL_ALIGNMENT_LEFT, true)
	_next.visible = _lesson.show_next


func refresh(
	suspended: bool, primed_copy: StringName, active_copy: StringName, target_kind: StringName
) -> void:
	visible = not suspended and not _lesson.is_empty()
	_position_for_history()
	_click_targets.clear()
	_click_areas.clear()
	_scroll_areas.clear()
	if not visible:
		_spotlight.hide()
		_restrict_rank(null, -1)
		return
	_regions.clear()
	_guided_rank_picker = null
	_guided_rank_index = -1
	if _next.visible:
		_allow_click(_next)
	_light(_live_score)
	var instruction := ""
	if _lesson.has("flip_card_id"):
		instruction = _hand_action(_lesson.flip_card_id, "Right-click card %d to turn it over.", MOUSE_BUTTON_RIGHT)
	elif _lesson.has("ability"):
		instruction = _guide_ability(_lesson.ability, primed_copy, active_copy, target_kind)
	else:
		match _lesson.get("command", &""):
			Kinds.SET_READY:
				instruction = _guide_draw(_lesson.draw) if _lesson.has("draw") else _button(
					_controls.get_node("MainControls/ReadyButton"), "Press Ready."
				)
			Kinds.LOCK_HAND:
				instruction = _guide_hand()
			Kinds.CHOOSE_ABILITY_DISCARDS:
				instruction = _guide_discard()
	_light_overview(_lesson.get("spotlight", &""))
	if _round_reveal.is_presenting_score():
		_light(_round_reveal)
	for card_id in _controls.staged_order():
		_light(_card(card_id))
	_restrict_rank(_guided_rank_picker, _guided_rank_index)
	if _current_instruction != instruction:
		_current_instruction = instruction
		Icons.write(_action, instruction, HORIZONTAL_ALIGNMENT_LEFT, true)
	_action.visible = not instruction.is_empty()
	_update_spotlight()


func _position_for_history() -> void:
	var guide_position := _resting_position
	var drawer_layer := _history_layer
	if visible and _lesson.get("spotlight", &"") == &"history" and _history_drawer.is_visible_in_tree():
		var drawer_end: Vector2 = _table.get_global_transform().affine_inverse() * _history_drawer.get_global_rect().end
		guide_position.x = maxf(guide_position.x, drawer_end.x + HISTORY_GAP)
		drawer_layer = z_index + 1 - _history_drawer.get_parent().z_index
	position = guide_position
	_history_drawer.z_index = drawer_layer


func blocks_pointer(event: InputEventMouseButton) -> bool:
	if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if not event.pressed:
			var was_allowed := _allowed_presses.erase(event.button_index)
			return is_visible_in_tree() and not was_allowed
		_allowed_presses.erase(event.button_index)
		if not is_visible_in_tree():
			return false
		if not allows_click(get_viewport().gui_get_hovered_control(), event.button_index):
			return true
		_allowed_presses[event.button_index] = true
		return false
	if not is_visible_in_tree():
		return false
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return not _in_area(get_viewport().gui_get_hovered_control(), _scroll_areas)
	return true


func allows_click(control: Control, mouse_button := MOUSE_BUTTON_LEFT) -> bool:
	if mouse_button == MOUSE_BUTTON_LEFT and _in_area(control, _click_areas):
		return true
	while is_instance_valid(control):
		if _click_targets.has(control):
			return _click_targets[control] == mouse_button
		# A button inside a card is its own action, not a click on the card.
		if control is BaseButton:
			break
		control = control.get_parent_control()
	return false


func _in_area(control: Control, areas: Array[Control]) -> bool:
	if control != null:
		for area in areas:
			if control == area or area.is_ancestor_of(control):
				return true
	return false


func _allow_click(control: Control, mouse_button := MOUSE_BUTTON_LEFT) -> void:
	if is_instance_valid(control) and control.is_visible_in_tree():
		_click_targets[control] = mouse_button


func _restrict_rank(picker: OptionButton, index: int) -> void:
	if _rank_picker == picker and _rank_index == index:
		return
	if is_instance_valid(_rank_picker):
		for item in _rank_picker.item_count:
			_rank_picker.set_item_disabled(item, false)
	_rank_picker = picker
	_rank_index = index
	if is_instance_valid(picker):
		for item in picker.item_count:
			picker.set_item_disabled(item, item != index)


func _guide_ability(
	ability: Dictionary, primed_copy: StringName, active_copy: StringName, target_kind: StringName
) -> String:
	var target_id := str(ability.get("player_id", ""))
	var self_target := not target_id.is_empty() and target_id == _bottom_seat.player_id()
	if _targeting.visible:
		if active_copy != ability.copy_id:
			return _button(_targeting.get_node("Panel/Layout/CancelButton"), "Cancel and choose %s." % ability.name)
		match target_kind:
			&"player":
				if self_target:
					return _guide_ability_card(ability, "Left-click %s to play it on yourself." % ability.name)
				for path in ["TableLayer/TopSeat", "TableLayer/LeftSeat", "TableLayer/RightSeat"]:
					var seat: PlayerSeat = _table.get_node(path)
					if seat.player_id() == target_id:
						_light(seat.get_node("Avatar"))
						_allow_click(seat)
						var player_name: Label = seat.get_node("Info/Name")
						return "Click %s’s portrait." % player_name.text
			&"suit":
				return _button(_targeting.option_button(ability.suit), "Choose %s." % Types.suit_name(ability.suit))
			&"full_card", &"card":
				var selected := _targeting.hand_choice_values()
				for id in selected:
					if str(id) != str(ability.card_id):
						return _hand_action(id, "Click card %d again to remove it from the selection.")
				if str(ability.card_id) in selected:
					return _button(_targeting.get_node("Panel/Layout/CommitButton"), "Click Activate.")
				return _hand_action(ability.card_id, "Left-click card %d to select it.")
		return ""
	if active_copy == ability.copy_id:
		return ""
	if primed_copy == ability.copy_id:
		var instruction := "Left-click %s to play it on yourself." if self_target else "Left-click %s to play it."
		return _guide_ability_card(ability, instruction % ability.name)
	return _guide_ability_card(ability, "Right-click %s to prime it." % ability.name, MOUSE_BUTTON_RIGHT)


func _guide_ability_card(ability: Dictionary, instruction: String, mouse_button := MOUSE_BUTTON_LEFT) -> String:
	if not _abilities.get_node("Drawer").visible:
		return _button(_abilities.get_node("ToggleButton"), "Open Abilities to find %s." % ability.name)
	var card_rect := _abilities.ability_focus_rect(ability.copy_id)
	if not card_rect.has_area():
		var scroll: ScrollContainer = _abilities.get_node("Drawer/Layout/Scroll")
		_light(scroll)
		_scroll_areas.append(scroll)
		_allow_click(scroll.get_v_scroll_bar())
		return "Scroll to %s." % ability.name
	_regions.append(card_rect)
	_allow_click(_abilities.ability_card_control(ability.copy_id), mouse_button)
	return instruction


func _guide_draw(draw: Dictionary) -> String:
	for context: int in Types.Context.values():
		var selected := _controls.draw_quantity(context)
		if selected > 0 and selected != int(draw.get(context, 0)):
			return _button(_controls.draw_quantity_button(context, selected),
				"Click %d again to clear the %s draw." % [selected, Types.context_name(context)])
	for context: int in draw:
		var amount: int = draw[context]
		if _controls.draw_quantity(context) != amount:
			return _button(_controls.draw_quantity_button(context, amount),
				"Click %d under the %s pile." % [amount, Types.context_name(context)])
	return _button(_controls.get_node("StartControls/ReadyButton"), "Press Ready to draw those halves.")


func _guide_hand() -> String:
	var targets: Dictionary = _lesson.hand_targets
	var staged := _controls.staged_order()
	for id in staged:
		var choices: Array = targets.get(id, [])
		var half := int(_controls.staged_selection(id).get("half_index", -1))
		if not choices.any(func(choice: Dictionary): return choice.half_index == half):
			return _hand_action(id, "Click card %d to deselect it.")
	for id in targets:
		var card := _card(id)
		if card == null:
			continue
		var choices: Array = targets[id]
		var joker: Dictionary = choices[0].get("joker", {})
		if not joker.is_empty():
			var values := _controls.joker_draft_values(id, joker.half_index)
			var number := _hand_number(id)
			if joker.has("context") and values.x != joker.context:
				return _button(card.joker_choice_button(joker.half_index, &"context", joker.context),
					"On card %d, choose %s for the Joker’s context." % [number, Types.context_name(joker.context)])
			if joker.has("suit") and values.y != joker.suit:
				return _button(card.joker_choice_button(joker.half_index, &"suit", joker.suit),
					"On card %d, choose %s for the Joker’s suit." % [number, Types.suit_name(joker.suit)])
			if joker.has("rank") and values.z != joker.rank:
				_guided_rank_picker = card.joker_rank_picker(joker.half_index)
				_guided_rank_index = int(joker.rank)
				return _button(_guided_rank_picker, "On card %d, open Rank and choose %d." % [number, joker.rank])
	var next_id: StringName
	for id: StringName in targets:
		if id not in staged and (next_id.is_empty() or bool(targets[id][0].required)):
			next_id = id
			if bool(targets[id][0].required):
				break
	if staged.size() >= int(_lesson.hand_size):
		if staged.size() > int(_lesson.hand_size) or (not next_id.is_empty() and targets[next_id][0].required):
			for id in staged:
				if not bool(targets[id][0].required):
					return _hand_action(id, "Click card %d to make room for the required card.")
		return _button(_controls.get_node("HandPlayControls/ActionRow/SubmitButton"), "Click Submit Hand.")
	var next_card := _card(next_id)
	if next_card == null:
		return ""
	var top := 1 if next_card.orientation_flipped else 0
	var choices: Array = targets[next_id]
	if not choices.any(func(choice: Dictionary): return choice.half_index == top):
		return _hand_action(next_id, "Right-click card %d to turn it over.", MOUSE_BUTTON_RIGHT)
	return _hand_action(next_id, "Left-click card %d to select it.")


func _guide_discard() -> String:
	var confirm: Button = _abilities.get_node("Drawer/Layout/ConfirmKeep")
	if not confirm.disabled:
		return _button(confirm, "Click Confirm Keep %d." % _abilities.discard_keep_limit())
	for id in _abilities.unkept_discard_options():
		var bounds := _abilities.ability_focus_rect(id)
		if bounds.has_area():
			_regions.append(bounds)
			_allow_click(_abilities.ability_card_control(id))
	return "Click the abilities you want to keep."


func _light_overview(topic: StringName) -> void:
	match topic:
		&"hand":
			_regions.append(_controls.hand_focus_rect())
		&"clock":
			_light(_table.get_node("TableScenery/ContextClock"))
			_light(_table.get_node("TableScenery/SuitClock"))
		&"suit_clock":
			_light(_table.get_node("TableScenery/SuitClock"))
		&"piles":
			_light(_table.get_node("Center/Piles"))
		&"scoring":
			_light(_table.get_node("MatchScore"))
		&"controls":
			_light(_table.get_node("MenuButton"))
			_light(_table.get_node("HelpButton"))
			_light(_table.get_node("AbilityHistory/Toggle"))
		&"abilities":
			_light(_abilities.get_node("Drawer"))
			_light(_abilities.get_node("ToggleButton"))
			_light(_abilities.get_node("DetailsMode"))
			_allow_click(_abilities.get_node("ToggleButton"))
			_allow_click(_abilities.get_node("DetailsMode"))
			var scroll: ScrollContainer = _abilities.get_node("Drawer/Layout/Scroll")
			_click_areas.append(scroll)
			_scroll_areas.append(scroll)
		&"sort":
			_light(_table.get_node("SortControls"))
			_click_areas.append(_table.get_node("SortControls"))
		&"reveal":
			_light(_round_reveal)
			_click_areas.append(_round_reveal.get_node("Content/Navigation/Players"))
		&"help":
			_light(_table.get_node("HelpButton"))
			_allow_click(_table.get_node("HelpButton"))
		&"field":
			var fields: Control = _table.get_node("Center/Fields/FieldScroll/FieldRows")
			if fields.get_child_count() > 0:
				_light(fields.get_child(0))
				_allow_click(fields.get_child(0))
		&"history":
			_light(_table.get_node("AbilityHistory/Toggle"))
			_light(_history_drawer)
			_allow_click(_table.get_node("AbilityHistory/Toggle"))
			var scroll: ScrollContainer = _history_drawer.get_node("Margin/Layout/Scroll")
			_click_areas.append(scroll)
			_scroll_areas.append(scroll)


func _card(id: StringName) -> CardWidget:
	return _controls.card_widget(id) as CardWidget


func _hand_number(id: StringName) -> int:
	return _controls.local_hand_order().find(id) + 1


func _hand_action(id: StringName, instruction: String, mouse_button := MOUSE_BUTTON_LEFT) -> String:
	var number := _hand_number(id)
	if number == 0:
		return ""
	var card := _card(id)
	_light(card)
	_allow_click(card, mouse_button)
	return instruction % number


func _button(control: Button, instruction: String) -> String:
	if control == null or control.disabled:
		return ""
	_light(control)
	_allow_click(control)
	return instruction


func _light(control: Control) -> void:
	if is_instance_valid(control) and control.is_visible_in_tree():
		var bounds := control.get_global_rect().grow(5.0)
		if bounds not in _regions:
			_regions.append(bounds)


func _update_spotlight() -> void:
	var rects := PackedVector4Array()
	var to_local := _spotlight.get_global_transform().affine_inverse()
	for region in _regions:
		if region.has_area() and rects.size() < MAX_REGIONS and _spotlight.size.x > 0 and _spotlight.size.y > 0:
			var local := to_local * region
			var start := local.position / _spotlight.size
			var end := local.end / _spotlight.size
			rects.append(Vector4(start.x, start.y, end.x, end.y))
	_spotlight.show()
	if rects == _rendered_regions:
		return
	_rendered_regions = rects.duplicate()
	_material.set_shader_parameter("region_count", rects.size())
	rects.resize(MAX_REGIONS)
	_material.set_shader_parameter("focus_regions", rects)
