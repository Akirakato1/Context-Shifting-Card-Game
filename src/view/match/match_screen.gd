class_name MatchScreen
extends Control

signal intent_requested(kind: StringName, payload: Dictionary)
signal view_update_requested(view: Dictionary)
signal connection_action_requested(action: StringName)
signal settings_requested
signal leave_requested

const GameTypes = preload("res://src/core/common/game_types.gd")
const MatchState = preload("res://src/core/match/match_state.gd")
const Rules := preload("res://src/view/help/rules_and_cards_modal.tscn")
const AbilityDefinition := preload("res://src/core/abilities/ability_definition.gd")
const TableScenery := preload("res://src/view/match/table_scenery.gd")
const MatchButtonArt := preload("res://src/view/match/match_button_art.gd")
const MenuFeedback := preload("res://src/view/common/menu_button_feedback.gd")
const CardInteractionAudio := preload("res://src/view/match/card_interaction_audio.gd")
const GameplayPreferences := preload("res://src/view/app/gameplay_preferences.gd")
const CommandKinds := preload("res://src/core/commands/command_kinds.gd")
const AbilityFocusShader := preload("res://src/view/match/ability_focus.gdshader")
const GameIcons := preload("res://src/view/common/game_icons.gd")
const AbilityEffectAnimation := preload("res://src/view/match/ability_effect_animation.gd")
const EventKinds := preload("res://src/core/events/event_kinds.gd")
const SpectatorCockpit := preload("res://src/view/match/spectator_cockpit.gd")
const SpectatorSwitcher := preload("res://src/view/match/spectator_switcher.gd")
const PianoAudio := preload("res://src/view/match/piano_audio.gd")
const PianoKeyboard := preload("res://src/view/match/piano_keyboard.gd")
const BoardPen := preload("res://src/view/match/board_pen.gd")
const VIEW_UPDATE_INTERVAL_MSEC := 100
const MAX_FOCUS_REGIONS := 8
const RIGHT_TARGET_DRAWER_GAP := 12.0
const PHASE_NAMES := ["SETUP", "START", "MAIN PHASE 1", "HAND PLAY", "MAIN PHASE 2", "END", "COMPLETE"]
const OPENING_DRAW_WINDOW_MSEC := 2000
const DRAW_STAGGER := 0.15
const HISTORY_SCROLL_CENTER := Vector2(314, 1035)
const HISTORY_SCROLL_SIZE := Vector2(53, 55)
const ZETTY_SECRET := [KEY_Z, KEY_E, KEY_T, KEY_T, KEY_Y, KEY_O, KEY_N, KEY_E, KEY_G, KEY_A, KEY_I]
const ZETTY_KEY_INTERVAL_MSEC := 3000
const TOMATO_SEAT_PAN := {&"left": -0.85, &"right": 0.85, &"top": 0.0, &"bottom": 0.0}
const TOMATO_LAUNCH_Y := TableScenery.SCORE_BAR_TOP + 25.0
const TOMATO_OFF_TINT := Color(0.55, 0.55, 0.55)
const PIANO_TOGGLE_GAP := 7.0
const CONTEXT_EMBLEMS := [
	preload("res://assets/artwork/context_emblems/context_emblem_rish.png"),
	preload("res://assets/artwork/context_emblems/context_emblem_flourish.png"),
	preload("res://assets/artwork/context_emblems/context_emblem_fall.png"),
]

var _model: Dictionary = {}
var _active_ability: Dictionary = {}
var _pending_manipulation_jokers: Array = []
var _active_copy_id: StringName = &""
var _active_ability_phase := -1
var _primed_ability: Dictionary = {}
var _primed_copy_id: StringName
var _ability_commit_pending := false
var _target_step: StringName
var _eligible_seats: Array = []
var _selected_seats: Array = []
var _focus_regions := PackedVector4Array()
var _right_target_shift := 0.0
var _ability_focus := ColorRect.new()
var _focus_material := ShaderMaterial.new()
var _card_audio := CardInteractionAudio.new()
var _ability_effects := AbilityEffectAnimation.new()
var _connection_action: StringName = &""
var _timer_local_deadline_msec := -1
var _rules: Control
var _field_details: AcceptDialog
var _selected_sort := -1
var _history_items: Dictionary[int, Array] = {}
var _field_detail_text: RichTextLabel
var _draw_generation := 0
var _draw_speed := GameplayPreferences.DRAW_NORMAL
var _spectator_switcher := SpectatorSwitcher.new()
var _spectator_model: Dictionary = {}
var _spectator_views: Dictionary = {}
var _watched_player_id := ""
var _last_view_sent: Dictionary = {}
var _next_view_update_msec := 0
var _zetty_key_index := 0
var _zetty_last_key_msec := 0
var _tutorial_paused := false
var _piano_audio := PianoAudio.new()
var _board_pen := BoardPen.new()
var _pen_seat_index := 0

@export_group("Artwork")
@export var show_placeholder_guides := true
@export var match_score_art: StyleBoxTexture
@export var opponent_seat_art: StyleBoxTexture
@export var reveal_panel_art: StyleBoxTexture
@export var history_panel_art: StyleBoxTexture
@export var context_sort_art: Array[Texture2D]

@onready var _phase_sign: PhaseSign = $PhaseBadge
@onready var _round_sign: PhaseSign = $RoundBadge
@onready var _phase_instruction: Label = $PhaseInstruction
@onready var _timer: MatchTimer = $Header/Timer
@onready var _progress: Label = $MatchScore/Progress
@onready var _spectators: Label = $Header/Spectators
@onready var _top_seat = $TableLayer/TopSeat
@onready var _left_seat = $TableLayer/LeftSeat
@onready var _right_seat = $TableLayer/RightSeat
@onready var _bottom_seat = $TableLayer/BottomSeat
@onready var _side_seat_offsets := Vector2(_left_seat.offset_top, _left_seat.offset_bottom)
@onready var _active_effects = $Center/Fields
@onready var _round_result: Label = $Center/RoundResult
@onready var _phase_controls = $PhaseControls
@onready var _ability_panel: AbilityPanel = $AbilityPanel
@onready var _discard_notice: PanelContainer = $DiscardNotice
@onready var _discard_notice_title: Label = $DiscardNotice/Title
@onready var _zetty_notice: PanelContainer = $ZettyNotice
@onready var _zetty_notice_timer: Timer = $ZettyNotice/Timer
@onready var _targeting_overlay: TargetingOverlay = $TargetingOverlay
@onready var _history_toggle: Button = $AbilityHistory/Toggle
@onready var _history_drawer: PanelContainer = $AbilityHistory/Drawer
@onready var _history_rows: VBoxContainer = $AbilityHistory/Drawer/Margin/Layout/Scroll/Rows
@onready var _draw_animation = $DrawAnimation
@onready var _connection_overlay: Control = $ConnectionOverlay
@onready var _connection_message: Label = $ConnectionOverlay/Panel/Layout/Message
@onready var _connection_action_button: Button = $ConnectionOverlay/Panel/Layout/ActionButton
@onready var _suit_clock: Control = $TableScenery/SuitClock
@onready var _tomato_toggle: Button = $TomatoToggle
@onready var _tomato_effects = $TomatoEffects
@onready var _piano_toggle: Button = $PianoToggle
@onready var _piano_keyboard: PianoKeyboard = $PianoKeyboard
@onready var _tomato_protected_controls: Array[Control] = [
	$MenuButton, $HelpButton, $Header/Timer, $PhaseBadge, $RoundBadge, $ZettyNotice,
	$AbilityPanel/Drawer, $AbilityPanel/ToggleButton, $AbilityPanel/DetailsMode,
	$AbilityHistory/Drawer, $AbilityHistory/Toggle, $PracticeCompanion, $PracticeCompanion/Bubble,
	$DiscardNotice, $Tutorial, $PhaseControls/StartControls/ReadyButton, $PhaseControls/MainControls/ReadyButton,
	$PianoToggle, $PianoKeyboard,
]


func _ready() -> void:
	MatchButtonArt.skin(_tomato_toggle, MatchButtonArt.ROUND)
	_tomato_toggle.toggled.connect(_update_tomato_toggle)
	_update_tomato_toggle(_tomato_toggle.button_pressed)
	_suit_clock.item_rect_changed.connect(_align_tomato_toggle)
	MatchButtonArt.skin(_piano_toggle, MatchButtonArt.ROUND)
	_piano_toggle.toggled.connect(_update_piano_toggle)
	_piano_keyboard.note_changed.connect(_on_piano_key)
	_piano_audio.name = "PianoAudio"
	add_child(_piano_audio)
	_update_piano_toggle(false)
	add_child(_board_pen)
	move_child(_board_pen, $TableLayer.get_index())
	add_child(_board_pen.controls)
	move_child(_board_pen.controls, $RoundReveal.get_index())
	_board_pen.layer_requested.connect(func(payload: Dictionary): intent_requested.emit(&"pen_layer", payload))
	_board_pen.mode_selected_changed.connect(_on_pen_mode_selected)
	_spectator_switcher.name = "SpectatorSwitcher"
	_spectator_switcher.position = Vector2(68, 181)
	add_child(_spectator_switcher)
	move_child(_spectator_switcher, $MatchMenuDimmer.get_index())
	_spectator_switcher.player_selected.connect(_select_spectator_player)
	for seat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		seat.view_requested.connect(_select_spectator_player)
		seat.ability_target_requested.connect(_on_seat_target_requested)
	$PracticeCompanion.set_body_font(_phase_controls.score_font)
	_phase_controls.hand_reordered_manually.connect($PracticeCompanion.refresh_bubble)
	_phase_controls.hand_card_flipped.connect(func(_card: StringName, _half: int): $PracticeCompanion.refresh_bubble())
	_phase_controls.hand_draft_edited.connect($PracticeCompanion.refresh_bubble)
	$Tutorial/Margin/Content/Body.add_theme_font_override("normal_font", _phase_controls.score_font)
	$Tutorial/Margin/Content/Action.add_theme_font_override("normal_font", _phase_controls.score_font)
	$Tutorial/Margin/Content/Next.pressed.connect(func(): intent_requested.emit(&"tutorial_next", {}))
	_configure_artwork()
	_phase_instruction.add_theme_font_override("font", _phase_controls.score_font)
	_discard_notice_title.add_theme_font_override("font", _phase_controls.score_font)
	$ZettyNotice/Message.add_theme_font_override("font", _phase_controls.score_font)
	_zetty_notice_timer.timeout.connect(_zetty_notice.hide)
	_timer.add_theme_font_override("font", _phase_controls.score_font)
	_card_audio.name = "CardInteractionAudio"
	add_child(_card_audio)
	$TableScenery/ContextClock.transition_sound.connect(_card_audio.play)
	for sign in [_phase_sign, _round_sign]:
		sign.landed.connect(_card_audio.play.bind(&"phase_sign_land"))
		sign.pulling.connect(_card_audio.play.bind(&"phase_chain_pull"))
		sign.dropping.connect(_card_audio.play.bind(&"phase_chain_drop"))
	_timer.countdown_tick.connect(func(_seconds_left: int): _card_audio.play(&"match_countdown"))
	_ability_focus.name = "AbilityFocus"
	_ability_focus.z_index = 20
	_ability_focus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ability_focus.hide()
	_focus_material.shader = AbilityFocusShader
	_ability_focus.material = _focus_material
	add_child(_ability_focus)
	move_child(_ability_focus, _connection_overlay.get_index())
	_ability_focus.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ability_effects.name = "AbilityEffects"
	add_child(_ability_effects)
	_ability_effects.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	$RoundReveal/Content/HandName.add_theme_font_override("font", _phase_controls.score_font)
	_rules = Rules.instantiate()
	_rules.z_index = 40
	add_child(_rules)
	_rules.closed.connect(func():
		if _model.get("tutorial", {}).get("open_help", false):
			intent_requested.emit(&"tutorial_help_closed", {})
	)
	_field_details = AcceptDialog.new()
	_field_details.dialog_autowrap = true
	add_child(_field_details)
	_field_detail_text = GameIcons.label(_phase_controls.score_font, 18, Color("edf2fa"))
	_field_detail_text.custom_minimum_size = Vector2(424, 84)
	_field_details.add_child(_field_detail_text)
	_active_effects.details_requested.connect(_show_field_details)
	$MenuButton.pressed.connect(func():
		if $ConfirmLeave.visible:
			return
		_cancel_ability_focus()
		if _history_drawer.visible:
			_toggle_history()
		_set_match_menu_open(not $MatchMenu.visible)
	)
	$MatchMenuDimmer.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_set_match_menu_open(false)
	)
	$HelpButton.pressed.connect(func():
		_cancel_ability_focus()
		_set_match_menu_open(false)
		_rules.open(1 if _model.get("tutorial", {}).get("open_help", false) else 0)
		_refresh_tutorial()
	)
	$MatchMenu/Options/Settings.pressed.connect(func():
		_set_match_menu_open(false)
		settings_requested.emit()
	)
	$MatchMenu/Options/Leave.pressed.connect(func():
		if not $MatchMenu.visible or $ConfirmLeave.visible:
			return
		_set_match_menu_open(false)
		$ConfirmLeave.popup_centered()
	)
	$ConfirmLeave.confirmed.connect(func(): leave_requested.emit())
	_history_toggle.pressed.connect(_toggle_history)
	$SortControls/Rank.pressed.connect(_on_rank_sort_pressed)
	for i in 3:
		var button: Button = $SortControls.get_child(i)
		button.pressed.connect(_on_sort_pressed.bind(i))
		button.icon = CONTEXT_EMBLEMS[i]
		button.add_theme_font_override("font", _phase_controls.score_font)
		button.add_theme_font_size_override("font_size", 23)
		button.add_theme_constant_override("icon_max_width", 25)
		button.add_theme_constant_override("h_separation", 3)
		button.expand_icon = true
		var disc := context_sort_art[i] if i < context_sort_art.size() else null
		MatchButtonArt.skin(button, disc if disc != null else MatchButtonArt.ROUND)
	_refresh_sort_buttons()
	var start_piles: Array[Control] = [$Center/Piles/PileRise, $Center/Piles/PileFlourish, $Center/Piles/PileFall]
	_phase_controls.attach_start_keypads(start_piles)
	resized.connect(_position_cockpit)
	var toggle: Button = $AbilityPanel/ToggleButton
	toggle.offset_top = -88
	$AbilityPanel/DetailsMode.offset_top = -71
	$AbilityPanel/DetailsMode.offset_bottom = -17
	_position_cockpit()
	_top_seat.seat_position = &"top"
	_left_seat.seat_position = &"left"
	_right_seat.seat_position = &"right"
	_bottom_seat.seat_position = &"bottom"
	if not _phase_controls.intent_requested.is_connected(_on_phase_intent_requested):
		_phase_controls.intent_requested.connect(_on_phase_intent_requested)
	_phase_controls.card_target_requested.connect(_targeting_overlay.select_value)
	_phase_controls.half_target_requested.connect(_on_half_target_requested)
	_phase_controls.hand_reordered_manually.connect(_clear_context_sort)
	_phase_controls.hand_card_flipped.connect(func(card_id: StringName, top_half: int):
		if str(card_id) == str(_model.get("tutorial", {}).get("flip_card_id", "")):
			intent_requested.emit(&"tutorial_flip", {"card_id": str(card_id), "top_half": top_half})
	)
	_phase_controls.interaction_sound.connect(_card_audio.play)
	_ability_panel.interaction_sound.connect(_card_audio.play)
	_draw_animation.sound_requested.connect(_card_audio.play)
	$RoundReveal.sound_requested.connect(_card_audio.play)
	_ability_panel.ability_primed.connect(_on_ability_primed)
	_ability_panel.drawer_toggled.connect(_publish_view_changes.bind(true))
	_ability_panel.self_target_requested.connect(_on_self_target_requested)
	_ability_panel.ability_cancel_requested.connect(_cancel_ability_focus)
	_ability_panel.ability_activated.connect(_on_ability_activated)
	_ability_panel.discards_confirmed.connect(func(copy_ids: Array[String]):
		_on_phase_intent_requested(&"choose_ability_discards", {"copy_ids": copy_ids})
	)
	_targeting_overlay.commit_requested.connect(_on_targeting_commit_requested)
	_targeting_overlay.target_selected.connect(_card_audio.play.bind(&"target"))
	_targeting_overlay.closed.connect(_on_targeting_closed)
	_targeting_overlay.selection_changed.connect(_on_targeting_selection_changed)


func _configure_artwork() -> void:
	$TableScenery.show_placeholder_guides = show_placeholder_guides
	$Backdrop.visible = show_placeholder_guides
	_phase_controls.show_placeholder_guides = show_placeholder_guides
	for seat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		seat.show_placeholder_guides = show_placeholder_guides
		seat.seat_art = opponent_seat_art
	var art_by_panel := {
		$MatchScore: match_score_art if match_score_art != null else MatchButtonArt.surface(MatchButtonArt.BAR),
		$RoundReveal: reveal_panel_art,
		_history_drawer: history_panel_art,
	}
	for panel: PanelContainer in art_by_panel:
		var artwork: StyleBoxTexture = art_by_panel[panel]
		if artwork != null:
			panel.add_theme_stylebox_override("panel", artwork)
		elif not show_placeholder_guides:
			panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	MatchButtonArt.skin($SortControls/Rank, MatchButtonArt.PILL)
	for button: Button in [
		$MenuButton, $MatchMenu/Options/Settings, $MatchMenu/Options/Leave,
		$ConfirmLeave.get_ok_button(), $ConfirmLeave.get_cancel_button(),
		$Tutorial/Margin/Content/Next, _connection_action_button,
	]:
		MenuFeedback.skin(button, MatchButtonArt.ACTION)
	MenuFeedback.skin($HelpButton, MatchButtonArt.ROUND)


func render(model: Dictionary) -> void:
	var players := SpectatorCockpit.players(model)
	if players.is_empty():
		_spectator_model.clear()
		_spectator_views.clear()
		_watched_player_id = ""
		_spectator_switcher.hide()
		_render_match(model)
		return
	if model.get("phase") != _spectator_model.get("phase") or model.get("round_number") != _spectator_model.get("round_number"):
		_spectator_views.clear()
	_spectator_model = model.duplicate()
	_merge_spectator_views(model.get("spectator_views", {}))
	var player := _spectator_player(players, _watched_player_id)
	if player.is_empty() and bool(model.get("recording", false)):
		player = _spectator_player(players, str(model.get("replay_preferred_player_id", "")))
	if player.is_empty():
		player = players[0]
	_watched_player_id = str(player.player_id)
	_render_match(SpectatorCockpit.project(model, player, _spectator_views.get(_watched_player_id, {})))
	_render_spectator_switcher(players)


func replay_viewpoint() -> String:
	return _watched_player_id


func replay_animation_active() -> bool:
	return _ability_effects.is_presenting() or $RoundReveal.is_presenting_score()


func update_spectator_views(views: Dictionary) -> void:
	if _spectator_model.is_empty() or not _merge_spectator_views(views):
		return
	var players := SpectatorCockpit.players(_spectator_model)
	var player := _spectator_player(players, _watched_player_id)
	if player.is_empty():
		return
	_model = SpectatorCockpit.project(_spectator_model, player, _spectator_views.get(_watched_player_id, {}))
	_render_phase_controls()
	_render_abilities(false, false)
	_render_spectator_switcher(players)


func _merge_spectator_views(views: Dictionary) -> bool:
	var watched_changed := false
	for player_id: String in views:
		var view: Dictionary = views[player_id]
		var previous: Dictionary = _spectator_views.get(player_id, {})
		if (
			view.get("phase") != _spectator_model.get("phase")
			or view.get("round_number") != _spectator_model.get("round_number")
			or int(view.get("revision", -1)) <= int(previous.get("revision", -2))
		):
			continue
		_spectator_views[player_id] = view
		watched_changed = watched_changed or player_id == _watched_player_id
	return watched_changed


func _spectator_player(players: Array, player_id: String) -> Dictionary:
	for player: Dictionary in players:
		if str(player.player_id) == player_id:
			return player
	return {}


func _select_spectator_player(player_id: String) -> void:
	var players := SpectatorCockpit.players(_spectator_model)
	var player := _spectator_player(players, player_id)
	if player.is_empty():
		return
	_spectator_switcher.dismiss_notice()
	if _watched_player_id != player_id:
		_ability_effects.clear()
		_watched_player_id = player_id
		_render_match(SpectatorCockpit.project(_spectator_model, player, _spectator_views.get(player_id, {})))
	_render_spectator_switcher(players)


func _render_spectator_switcher(players: Array) -> void:
	_spectator_switcher.render(players, _watched_player_id,
		str(_model.get("watch_ability", {}).get("display_name", "")),
		bool(_model.get("watch_layout", {}).get("targeting", false)),
		not bool(_model.get("recording", false)))


func _render_match(model: Dictionary) -> void:
	var entered_hand_play: bool = (
		int(model.get("phase", -1)) == GameTypes.Phase.HAND_PLAY
		and (_model.get("phase") != model.get("phase") or _model.get("round_number") != model.get("round_number"))
	)
	var entered_main_one: bool = int(model.get("phase", -1)) == GameTypes.Phase.MAIN_1 and (
		_model.get("phase") != model.get("phase")
		or _model.get("round_number") != model.get("round_number")
		or _model.get("private_player_id") != model.get("private_player_id")
	)
	if not _model.is_empty() and (
		entered_hand_play or _model.get("private_player_id") != model.get("private_player_id")
		or (bool(model.get("frozen", false)) and not bool(_model.get("frozen", false)))
	):
		_cancel_draws()
	var switched_view: bool = model.get("watching", false) and _model.get("private_player_id") != model.get("private_player_id")
	var draws := {} if switched_view or entered_hand_play else _incoming_draws(model)
	if bool(model.get("frozen", false)) and not bool(_model.get("frozen", false)):
		_piano_keyboard.release_pointer()
		_piano_keyboard.clear_notes()
		_piano_audio.stop_all()
	var origins: Array[Vector2] = []
	if not draws.is_empty() and not _model.is_empty():
		origins = _pile_origins()
	_play_new_round_result(model)
	_model = model.duplicate(true)
	_piano_keyboard.set_player_seats(_model.get("players", []))
	for player: Dictionary in _model.get("players", []):
		if str(player.get("player_id", "")) == str(_model.get("private_player_id", "")):
			_pen_seat_index = int(player.get("seat_index", 0))
			break
	_card_audio.clown_mode = bool(_model.get("local_zetty_enabled", false))
	_tomato_toggle.visible = (
		not str(_model.get("private_player_id", "")).is_empty()
		and not bool(_model.get("watching", false))
		and not bool(_model.get("is_tutorial", false))
	)
	_piano_toggle.visible = _tomato_toggle.visible and int(_model.get("phase", -1)) < GameTypes.Phase.COMPLETE
	_piano_keyboard.visible = _piano_toggle.visible and _piano_toggle.button_pressed
	if not bool(_model.get("can_toggle_zetty", false)):
		_zetty_key_index = 0
	for card: Dictionary in draws.get("cards", []):
		_phase_controls.set_draw_pending(StringName(card.card_id), true)
	for ability: Dictionary in draws.get("abilities", []):
		_ability_panel.set_draw_pending(StringName(ability.copy_id), true)
	_rules.render(_model)
	_render_header()
	_render_context_and_piles()
	_render_seats()
	_render_active_effects()
	_render_phase_controls()
	$PracticeCompanion.render(_model, _phase_controls)
	if bool(_model.get("recording", false)):
		$PracticeCompanion.hide()
	_render_abilities(entered_main_one)
	_render_connection_state()
	$RoundReveal.render(_model)
	$Tutorial.render_lesson(_model.get("tutorial", {}))
	_refresh_tutorial()
	_refresh_piano_input()
	_refresh_pen_input()
	if not draws.is_empty():
		_play_draws.call_deferred(draws, origins, _draw_generation)


func set_tutorial_paused(paused: bool) -> void:
	_tutorial_paused = paused
	_refresh_tutorial()
	_refresh_piano_input()


func _refresh_tutorial() -> void:
	if not bool(_model.get("is_tutorial", false)):
		return
	var paused: bool = (
		_tutorial_paused or _connection_overlay.visible or _rules.visible or _field_details.visible
		or $MatchMenu.visible or $ConfirmLeave.visible
	)
	$Tutorial.refresh(paused, _primed_copy_id, _active_copy_id, _target_step)


func _play_new_round_result(model: Dictionary) -> void:
	var player := str(model.get("private_player_id", ""))
	var winner := str(model.get("last_round_winner_id", ""))
	if player.is_empty() or winner.is_empty() or player != str(_model.get("private_player_id", "")):
		return
	var phase := int(model.get("phase", -1))
	var previous_phase := int(_model.get("phase", -1))
	var entered_end := phase == GameTypes.Phase.END and previous_phase != GameTypes.Phase.END
	# When no discards are due, a finalized round goes straight to the next Start.
	var skipped_end := (
		phase == GameTypes.Phase.START and previous_phase == GameTypes.Phase.MAIN_2
		and int(model.get("round_number", 0)) > int(_model.get("round_number", 0))
	)
	if entered_end or skipped_end:
		_card_audio.play(&"round_win" if winner == player else &"round_loss")


func set_draw_speed(speed: int) -> void:
	_draw_speed = speed
	if speed == GameplayPreferences.DRAW_SKIP:
		_cancel_draws()
	else:
		_draw_animation.set_playback_speed(float(speed))


func _match_modal_open() -> bool:
	return (
		_connection_overlay.visible or _rules.visible or _field_details.visible
		or $MatchMenu.visible or $ConfirmLeave.visible or _targeting_overlay.visible
	)


func handle_zetty_key(event: InputEventKey) -> bool:
	var focused := get_viewport().gui_get_focus_owner()
	if (
		not bool(_model.get("can_toggle_zetty", false)) or _match_modal_open()
		or focused is LineEdit or focused is TextEdit
		or event.ctrl_pressed or event.alt_pressed or event.meta_pressed
	):
		_zetty_key_index = 0
		return false
	if event.echo:
		return false
	var now := Time.get_ticks_msec()
	if now - _zetty_last_key_msec > ZETTY_KEY_INTERVAL_MSEC:
		_zetty_key_index = 0
	if event.keycode != ZETTY_SECRET[_zetty_key_index]:
		_zetty_key_index = 0
		if event.keycode != ZETTY_SECRET[0]:
			return false
	_zetty_last_key_msec = now
	_zetty_key_index += 1
	if _zetty_key_index == ZETTY_SECRET.size():
		_zetty_key_index = 0
		intent_requested.emit(CommandKinds.TOGGLE_ZETTY, {})
	return true


func handle_match_hotkey(action: StringName, repeat: bool) -> bool:
	if _match_modal_open():
		return false
	if repeat:
		return true
	match action:
		GameplayPreferences.HOTKEY_READY:
			var ready: Button = _phase_controls.get_node(
				"StartControls/ReadyButton" if _model.get("phase") == GameTypes.Phase.START else "MainControls/ReadyButton"
			)
			if $Tutorial.visible and not $Tutorial.allows_click(ready):
				return false
			if _phase_controls.visible:
				_phase_controls.trigger_ready_shortcut()
		GameplayPreferences.HOTKEY_ABILITIES:
			var toggle: Button = $AbilityPanel/ToggleButton
			if $Tutorial.visible and not $Tutorial.allows_click(toggle):
				return false
			if toggle.is_visible_in_tree() and not toggle.disabled:
				toggle.pressed.emit()
		GameplayPreferences.HOTKEY_HISTORY:
			if $Tutorial.visible and not $Tutorial.allows_click(_history_toggle):
				return false
			_toggle_history()
	return true


func _set_match_menu_open(open: bool) -> void:
	if $MatchMenu.visible == open:
		return
	$MatchMenu.visible = open
	$MatchMenuDimmer.visible = open
	if open:
		$MatchMenu/Options/Settings.grab_focus()
	else:
		$MenuButton.grab_focus()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_cancel"):
		return
	if $MatchMenu.visible:
		_set_match_menu_open(false)
		get_viewport().set_input_as_handled()
	elif bool(_model.get("is_tutorial", false)) and not _tutorial_paused and not _match_modal_open():
		_set_match_menu_open(true)
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if _board_pen.drawing():
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_board_pen.end_stroke()
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion:
			var point: Vector2 = get_global_transform_with_canvas().affine_inverse() * event.position
			_board_pen.continue_stroke(point if _pen_pointer_allowed(point) else Vector2.INF)
	if not bool(_model.get("is_tutorial", false)):
		return
	if event is InputEventMouseButton:
		_refresh_tutorial()
		if $Tutorial.blocks_pointer(event):
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"ui_accept") and $Tutorial.visible:
		var focused := get_viewport().gui_get_focus_owner()
		if focused != null and not $Tutorial.allows_click(focused):
			focused.release_focus()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _board_pen.mode_selected() and _pen_pointer_allowed(event.position):
			_board_pen.begin_stroke(event.position)
			accept_event()
			return
	if (
		not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT
		or not event.pressed or not _tomato_toggle.visible or not _tomato_toggle.button_pressed
		or _match_modal_open() or _ability_focus.visible or bool(_model.get("frozen", false))
	):
		return
	var board := _tomato_board_rect()
	var click := (event as InputEventMouseButton).position
	if not board.has_point(click):
		return
	var hovered := get_viewport().gui_get_hovered_control()
	if hovered is BaseButton or hovered is ScrollContainer:
		return
	var protected := _tomato_protected_rects()
	if protected.any(func(region: Rect2): return region.has_point(click)):
		return

	var actor := str(_model.get("private_player_id", ""))
	var board_uv := (click - board.position) / board.size
	var payload := {"board_uv": [board_uv.x, board_uv.y], "target_player_id": "", "variant": randi_range(0, 1)}
	var point := get_global_transform_with_canvas() * click
	for seat: PlayerSeat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		var crop := seat.portrait_face_rect()
		if not crop.has_point(point):
			continue
		var face_uv := seat.portrait_face_uv(point, crop)
		payload.target_player_id = seat.player_id()
		payload["face_uv"] = [face_uv.x, face_uv.y]
		break
	var tray := TableScenery.HAND_TRAY_RECT
	var launch := Vector2(randf_range(tray.position.x, tray.end.x), TOMATO_LAUNCH_Y)
	var view_scale := size / TableScenery.BASE
	payload["flight_msec"] = _tomato_flight_msec(launch, click / view_scale)
	_play_tomato(payload, actor, protected, launch * view_scale)
	if not bool(_model.get("is_practice", false)):
		intent_requested.emit(&"throw_tomato", payload)
	accept_event()


func present_tomato_event(payload: Dictionary) -> void:
	var actor := str(payload.get("source_player_id", ""))
	if actor == str(_model.get("private_player_id", "")) and not bool(_model.get("watching", false)):
		return
	_play_tomato(payload, actor, _tomato_protected_rects())


func present_piano_note(payload: Dictionary) -> void:
	if bool(_model.get("frozen", false)):
		return
	var source := StringName(payload.get("player_id", ""))
	if String(source) == str(_model.get("private_player_id", "")) and not bool(_model.get("watching", false)):
		return
	_play_piano_note(source, int(payload.get("note", -1)), bool(payload.get("pressed", false)))


func present_pen_layer(payload: Dictionary, skip_local_echo := false) -> void:
	if skip_local_echo and payload.get("player_id") == _model.get("private_player_id"):
		return
	_board_pen.replace_layer(payload)


func clear_pen_layers() -> void:
	_board_pen.clear_layers()


func _on_piano_key(note: int, pressed: bool) -> void:
	var source := StringName(_model.get("private_player_id", ""))
	if source.is_empty() or not is_inside_tree():
		return
	_play_piano_note(source, note, pressed)
	if not bool(_model.get("is_practice", false)):
		intent_requested.emit(&"piano_note", {"note": note, "pressed": pressed})


func _play_piano_note(source: StringName, note: int, pressed: bool) -> void:
	if source.is_empty() or note < GameTypes.PIANO_NOTE_MIN or note > GameTypes.PIANO_NOTE_MAX:
		return
	var previous := _piano_keyboard.set_source_note(source, note if pressed else -1)
	if pressed:
		_piano_audio.press(source, note)
	elif previous >= 0:
		_piano_audio.release(source, previous)


func _play_tomato(
	payload: Dictionary, actor: String, protected: Array[Rect2], launch := Vector2.INF
) -> void:
	var board := _tomato_board_rect()
	var board_uv: Array = payload.board_uv
	var impact := board.position + board.size * Vector2(float(board_uv[0]), float(board_uv[1]))
	var target := str(payload.target_player_id)
	var target_seat := _tomato_seat(target)
	var first_person := (
		not target.is_empty() and target == str(_model.get("private_player_id", ""))
		and not bool(_model.get("watching", false))
	)
	if payload.has("face_uv"):
		var face_uv := Vector2(float(payload.face_uv[0]), float(payload.face_uv[1]))
		if first_person:
			var camera_size := TableScenery.BASE * minf(board.size.x / TableScenery.BASE.x, board.size.y / TableScenery.BASE.y)
			impact = board.get_center() - camera_size * 0.5 + face_uv * camera_size
		elif target_seat != null:
			var crop := target_seat.portrait_face_rect()
			if crop.has_area():
				var screen_point := target_seat.portrait_face_point(face_uv, crop)
				impact = get_global_transform_with_canvas().affine_inverse() * screen_point
				impact = impact.clamp(board.position, board.end)
	var source_seat := _tomato_seat(actor)
	var direction: StringName = source_seat.seat_position if source_seat != null else &"bottom"
	var show_flight := launch.is_finite() and not first_person
	var flight_msec := int(payload.get("flight_msec", GameTypes.TOMATO_FLIGHT_DEFAULT_MSEC))
	_tomato_effects.configure(board, protected)
	_tomato_effects.throw_at(
		launch if show_flight else impact, impact, float(TOMATO_SEAT_PAN.get(direction, 0.0)),
		show_flight, first_person, int(payload.variant), direction, flight_msec
	)


static func _tomato_flight_msec(origin: Vector2, impact: Vector2) -> int:
	var tray := TableScenery.HAND_TRAY_RECT
	var shortest := TOMATO_LAUNCH_Y - TableScenery.SCORE_BAR_TOP
	var longest := Vector2(maxf(tray.end.x, TableScenery.BASE.x - tray.position.x), TOMATO_LAUNCH_Y).length()
	var fraction := clampf(inverse_lerp(shortest, longest, origin.distance_to(impact)), 0.0, 1.0)
	return roundi(lerpf(GameTypes.TOMATO_FLIGHT_MIN_MSEC, GameTypes.TOMATO_FLIGHT_MAX_MSEC, fraction))


func _tomato_seat(player_id: String) -> PlayerSeat:
	if player_id.is_empty():
		return null
	for seat: PlayerSeat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		if seat.player_id() == player_id:
			return seat
	return null


func _tomato_board_rect() -> Rect2:
	return Rect2(Vector2.ZERO, Vector2(size.x, size.y * TableScenery.SCORE_BAR_TOP / TableScenery.BASE.y))


func _tomato_protected_rects() -> Array[Rect2]:
	var result: Array[Rect2] = []
	var board := _tomato_board_rect()
	var local := get_global_transform_with_canvas().affine_inverse()
	# The field badges and center panels can show through the splat. Keep the actual reveal buttons clear.
	var protected_controls := _tomato_protected_controls + [_spectator_switcher]
	protected_controls.append_array($RoundReveal/Content/Navigation/Players.get_children())
	for control: Control in protected_controls:
		if not control.is_visible_in_tree():
			continue
		var region: Rect2 = (local * (control.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, control.size))).intersection(board)
		if region.has_area():
			result.append(region)
	return result


func _incoming_draws(model: Dictionary) -> Dictionary:
	if _draw_speed == GameplayPreferences.DRAW_SKIP:
		return {}
	if not model.has("server_now_msec") or str(model.get("private_player_id", "")).is_empty():
		return {}
	if bool(model.get("frozen", false)) or bool(_model.get("frozen", false)):
		return {}
	if _model.is_empty():
		var started := int(model.get("phase_started_msec", -1))
		var age := int(model.get("server_now_msec", -1)) - started
		if (int(model.get("round_number", 0)) != 1 or int(model.get("phase", 0)) != GameTypes.Phase.MAIN_1
			or started < 0 or age < 0 or age > OPENING_DRAW_WINDOW_MSEC):
			return {}
	elif model.get("private_player_id") != _model.get("private_player_id") and not (
		str(_model.get("private_player_id", "")).is_empty() and _model.get("local_role") == "active"
	):
		return {}
	var cards := _new_draw_items(model, "private_hand", "card_id")
	var abilities := _new_draw_items(model, "private_abilities", "copy_id")
	return {} if cards.is_empty() and abilities.is_empty() else {"cards": cards, "abilities": abilities}


func _new_draw_items(model: Dictionary, inventory_key: String, id_key: String) -> Array:
	var existing := {}
	for item: Dictionary in _model.get(inventory_key, []):
		existing[str(item.get(id_key, ""))] = true
	if inventory_key == "private_hand" and _model.get("private_staging", {}).get("hand_locked", false):
		for selection: Dictionary in _model.private_staging.get("staged_submission", []):
			existing[str(selection.get("card_id", ""))] = true
	return model.get(inventory_key, []).filter(func(item: Dictionary):
		var id := str(item.get(id_key, ""))
		return not id.is_empty() and not existing.has(id)
	)


func _pile_origins() -> Array[Vector2]:
	var origins: Array[Vector2] = []
	for context in 3:
		origins.append(get_node("Center/Piles/Pile%s" % _context_name(context)).draw_origin())
	origins.append($Center/Piles/PileAbility.draw_origin())
	return origins


func _play_draws(draws: Dictionary, origins: Array, generation: int) -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_inside_tree() or generation != _draw_generation:
		return
	if origins.is_empty():
		origins = _pile_origins()
	var delay := 0.0
	for card: Dictionary in draws.cards:
		var id := StringName(card.card_id)
		var sources: Array[Vector2] = []
		for half_key in ["first", "second"]:
			var half: Dictionary = card.get(half_key, {})
			var context := int(half.get("base_context", half.get("effective_context", 0)))
			sources.append(origins[clampi(context, 0, 2)])
		var destination := func(): return _phase_controls.card_widget(id)
		var flight: Control = _draw_animation.play_hand_draw(card, sources, destination, delay)
		_track_draw_landing(flight, id, false, generation)
		delay += DRAW_STAGGER
	var catalog: Dictionary = _model.get("ability_catalog", {})
	for ability: Dictionary in draws.abilities:
		var id := StringName(ability.copy_id)
		var card := ability.duplicate(true)
		card.merge(catalog.get(str(ability.get("ability_id", "")), {}), true)
		var destination := func(): return _ability_panel.draw_destination(id)
		var flight: Control = _draw_animation.play_ability_draw(card, origins[3], destination, delay)
		_track_draw_landing(flight, id, true, generation)
		delay += DRAW_STAGGER


func _track_draw_landing(flight: Control, id: StringName, ability: bool, generation: int) -> void:
	if flight != null:
		flight.connect(&"landed", _reveal_draw_destination.bind(id, ability, generation), CONNECT_ONE_SHOT)
		flight.tree_exited.connect(_reveal_draw_destination.bind(id, ability, generation), CONNECT_ONE_SHOT)
	else:
		_reveal_draw_destination(id, ability, generation)


func _reveal_draw_destination(id: StringName, ability: bool, generation: int) -> void:
	if generation != _draw_generation or not is_inside_tree():
		return
	if ability:
		_ability_panel.set_draw_pending(id, false)
	else:
		_phase_controls.set_draw_pending(id, false)


func _cancel_draws() -> void:
	_draw_generation += 1
	_draw_animation.cancel()
	_phase_controls.clear_pending_draws()
	_ability_panel.clear_pending_draws()


func _process(_delta: float) -> void:
	if _timer_local_deadline_msec >= 0:
		_update_timer(maxi(0, _timer_local_deadline_msec - Time.get_ticks_msec()))
	if _ability_focus.visible:
		_update_focus_regions()
	_refresh_tutorial()
	if _piano_toggle.visible:
		_refresh_piano_input()
	_refresh_pen_input()
	if _tomato_effects.has_active_throws():
		_tomato_effects.configure(_tomato_board_rect(), _tomato_protected_rects())
	_publish_view_changes()


func _publish_view_changes(immediately := false) -> void:
	if (
		_model.get("local_role") == "spectator" or bool(_model.get("frozen", false))
		or bool(_model.get("is_tutorial", false))
		or str(_model.get("private_player_id", "")).is_empty()
	):
		_last_view_sent.clear()
		return
	var now := Time.get_ticks_msec()
	if not immediately and now < _next_view_update_msec:
		return
	_next_view_update_msec = now + VIEW_UPDATE_INTERVAL_MSEC
	var view: Dictionary = _phase_controls.observation_state()
	view.merge({
		"round_number": _model.get("round_number"), "phase": _model.get("phase"),
		"rank_ascending": _phase_controls.rank_sort_ascending(), "sort_context": _selected_sort,
		"ability_order": _ability_panel.observation_order(),
		"tray_open": _ability_panel.drawer_open(),
		"focus": str(_primed_copy_id) if _active_copy_id.is_empty() else str(_active_copy_id),
		"targeting": _targeting_overlay.visible,
	})
	if _targeting_overlay.visible:
		view["target_selection"] = _targeting_overlay.observation_state()
	if view != _last_view_sent:
		_last_view_sent = view
		view_update_requested.emit(view)


func handle_command_result(
	kind: StringName,
	accepted: bool,
	error_code: StringName,
	authoritative_phase: int
) -> void:
	_phase_controls.handle_command_result(kind, accepted, error_code, authoritative_phase)
	if kind == &"choose_ability_discards" and not accepted:
		_ability_panel.discard_rejected(error_code)
	if not accepted and kind in [
		&"stage_hand", &"lock_hand", &"unlock_hand", &"stage_manipulation", &"commit_manipulation",
		&"play_public_ability",
	]:
		_card_audio.play(&"invalid")
	if kind == &"stage_manipulation" and not accepted:
		if _targeting_overlay.visible:
			_targeting_overlay.cancel(&"rejected")
		else:
			_clear_active_ability()
	elif kind in [&"commit_manipulation", &"play_public_ability"]:
		_ability_commit_pending = false
		if kind == &"commit_manipulation":
			if accepted:
				_phase_controls.accept_manipulation_joker_choices(_pending_manipulation_jokers)
			_pending_manipulation_jokers = []
		if accepted:
			_card_audio.play(&"play")
			_clear_active_ability()
		elif (
			authoritative_phase == int(_model.get("phase", -1))
			and _active_ability_still_legal()
			and not _active_ability.get("choice_schema", {}).get("steps", []).is_empty()
		):
			_targeting_overlay.reopen()
		else:
			_clear_active_ability()


func _render_header() -> void:
	var phase_index := int(_model.get("phase", 0))
	var round_number := int(_model.get("round_number", 0))
	var phase_name: String = PHASE_NAMES[phase_index] if phase_index >= 0 and phase_index < PHASE_NAMES.size() else "UNKNOWN"
	_phase_sign.present_phase(phase_name, round_number)
	_round_sign.present_phase("ROUND %d" % round_number, round_number)
	var replay := bool(_model.get("recording", false))
	_timer.visible = not replay
	_timer.set_period(round_number, phase_index)
	var deadline := int(_model.get("phase_deadline_msec", -1))
	var server_now := int(_model.get(
		"server_now_msec", _model.get("now_msec", deadline)
	))
	var remaining := maxi(0, deadline - server_now) if deadline >= 0 else 0
	_timer_local_deadline_msec = Time.get_ticks_msec() + remaining if deadline >= 0 else -1
	_update_timer(remaining)
	var spectator_count := 0
	for player in _model.get("players", []):
		if player is Dictionary and bool(player.get("spectator", false)):
			spectator_count += 1
	_spectators.text = "REPLAY" if replay else "SPECTATORS  %d / 4" % spectator_count
	var progress_player := _progress_player()
	var victory_mode := int(_model.get("victory_mode", _lobby_setting("victory_mode", 0)))
	var target := int(_model.get(
		"victory_target", _lobby_setting("victory_target", GameTypes.default_victory_target(victory_mode))
	))
	if victory_mode == 1:
		_progress.text = "ROUND-WIN RACE  ·  %d / %d" % [int(progress_player.get("round_wins", 0)), target]
	else:
		_progress.text = "SCORE RACE  ·  %d / %d" % [int(progress_player.get("match_score", 0)), target]


func _update_timer(remaining_msec: int) -> void:
	var untimed := bool(_lobby_setting("no_time_limit", false))
	_timer.show_remaining(remaining_msec if _timer_local_deadline_msec >= 0 else -1,
		untimed, not bool(_model.get("frozen", false)))


func _render_context_and_piles() -> void:
	var active_context := int(_model.get("active_context", 0))
	var active_contexts := _active_contexts()
	var direction := int(_model.get("context_direction", 1))
	var is_selecting_hand := int(_model.get("phase", 0)) == GameTypes.Phase.HAND_PLAY and not str(_model.get("private_player_id", "")).is_empty()
	$TableScenery.render(active_context, direction, active_contexts, is_selecting_hand)
	var counts: Dictionary = _model.get("pile_counts", {})
	for context in 3:
		var pile = get_node("Center/Piles/Pile%s" % _context_name(context))
		var data: Dictionary = counts.get(str(context), counts.get(context, {}))
		var count := int(data.get("draw_count", -1))
		pile.render(count, int(data.get("capacity", MatchState.CONTEXT_PILE_CAPACITY)), context in active_contexts)
	var ability_deck: Dictionary = _model.get("ability_pile_count", {})
	var ability_count := int(ability_deck.get("draw_count", -1))
	$Center/Piles/PileAbility.render(ability_count, int(ability_deck.get("capacity", maxi(ability_count, 1))))
	_round_result.visible = bool(_model.get("last_round_nil", false))
	_round_result.text = "NIL ROUND  ·  no progress awarded" if _round_result.visible else ""


func _show_field_details(field_name: String, rules: String) -> void:
	_field_details.title = field_name
	GameIcons.write(_field_detail_text, rules, HORIZONTAL_ALIGNMENT_LEFT, true)
	_field_details.popup_centered(Vector2i(440, 150))


func _render_active_effects() -> void:
	var viewpoint := str(_model.get("private_player_id", ""))
	var targets: Dictionary[ScrollContainer, String] = {_phase_controls.score_effects: viewpoint}
	for seat: PlayerSeat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		var player_id := seat.player_id()
		targets[seat.score_effects] = "" if player_id == viewpoint else player_id
	_active_effects.render(_model, _phase_controls.score_font, targets)


func _render_seats() -> void:
	var active_players: Array = []
	for player in _model.get("players", []):
		if (
			player is Dictionary and bool(player.get("active", true))
			and not bool(player.get("spectator", false)) and not bool(player.get("pending", false))
		):
			active_players.append(player)
	active_players.sort_custom(func(a: Dictionary, b: Dictionary): return int(a.get("seat_index", 0)) < int(b.get("seat_index", 0)))
	var private_id := str(_model.get("private_player_id", ""))
	var viewing_as_spectator := private_id.is_empty()
	var local_player: Dictionary = {}
	var opponents: Array = []
	for player in active_players:
		if not private_id.is_empty() and str(player.get("player_id", "")) == private_id:
			local_player = player
		else:
			opponents.append(player)
	if local_player.is_empty() and not active_players.is_empty():
		local_player = active_players[0]
		opponents = active_players.slice(1)
	var phase := int(_model.get("phase", GameTypes.Phase.SETUP))
	var victory_mode := int(_model.get("victory_mode", GameTypes.VictoryMode.SCORE_RACE))
	var requests: Dictionary = _model.get("replacement_requests", {})
	var context_catalog: Array = _model.get("scoring_catalog", {}).get("context", [])
	# Spectator hands need room for a second card row above History.
	var side_seat_shift := -110.0 if viewing_as_spectator else 0.0
	for seat in [_left_seat, _right_seat]:
		seat.offset_top = _side_seat_offsets.x + side_seat_shift
		seat.offset_bottom = _side_seat_offsets.y + side_seat_shift
	_bottom_seat.render(
		local_player, phase, viewing_as_spectator, not viewing_as_spectator and not bool(_model.get("watching", false)),
		victory_mode, _request_for(requests, local_player), context_catalog
	)
	_bottom_seat.visible = (
		viewing_as_spectator or phase in [GameTypes.Phase.MAIN_2, GameTypes.Phase.END]
		or _bottom_seat.hand_submitted()
	)
	if viewing_as_spectator or not _bottom_seat.hand_submitted():
		_bottom_seat.scale = Vector2.ONE
		_bottom_seat.offset_top = 42.0 if phase == GameTypes.Phase.MAIN_2 else -16.0
		_bottom_seat.offset_bottom = _bottom_seat.offset_top + 53.0
	var opponent_seats := [_top_seat, _left_seat, _right_seat]
	for index in opponent_seats.size():
		var player: Dictionary = opponents[index] if index < opponents.size() else {}
		opponent_seats[index].render(
			player, phase, viewing_as_spectator, false, victory_mode, _request_for(requests, player), context_catalog
		)
		opponent_seats[index].set_view_selectable(
			bool(_model.get("watching", false)) and bool(player.get("connected", false))
		)


func _active_contexts() -> Array:
	var result: Array = _model.get("active_contexts", [])
	if result.is_empty():
		result = [int(_model.get("active_context", 0))]
	return result


func present_ability_events(events: Array) -> void:
	var viewpoint: String = str(_model.get("private_player_id", ""))
	events = events.filter(func(event: Variant) -> bool:
		return event is Dictionary and (not event.has("observed_player_id") or event.observed_player_id == viewpoint)
	)
	_mark_sabotaged_hand(events)
	for event in events:
		var payload: Dictionary = event.get("payload", {})
		match StringName(event.get("kind", "")):
			EventKinds.HAND_REPLENISHED:
				var automatic_halves := int(payload.get("automatic_halves", 0))
				if automatic_halves > 0 and payload.get("player_id") == _model.get("private_player_id"):
					_phase_controls.note_draw_timeout(int(payload.get("round_number", 0)), automatic_halves)
			EventKinds.ZETTY_TOGGLED:
				_show_zetty_notice(payload)
	var scenery: Control = $TableScenery
	var view_scale := scenery.size / TableScenery.BASE
	var transform := _ability_effects.get_global_transform().affine_inverse()
	var scenery_to_effects := transform * scenery.get_global_transform()
	var seats := {}
	for seat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		var id: String = seat.player_id()
		if id.is_empty():
			continue
		var bounds: Rect2 = seat.ability_target_rect() if seat.visible else _phase_controls.hand_focus_rect()
		seats[id] = transform * bounds
	var board := TableScenery.TABLE_RECT
	_ability_effects.set_regions(
		scenery_to_effects * Rect2(board.position * view_scale, board.size * view_scale),
		seats
	)
	_ability_effects.present(events, _model)


func _show_zetty_notice(payload: Dictionary) -> void:
	var player_id := str(payload.get("player_id", ""))
	for player: Dictionary in _model.get("players", []):
		if str(player.get("player_id", "")) != player_id:
			continue
		var player_name := str(player.get("name", "Player"))
		var enabled := bool(payload.get("enabled", false))
		$ZettyNotice/Message.text = _zetty_notice_text(player_name, enabled)
		_zetty_notice.show()
		_zetty_notice_timer.start()
		return


func _zetty_notice_text(player_name: String, enabled: bool) -> String:
	return "%s used a cheat code to %s Zetty." % [player_name, "summon" if enabled else "dismiss"]


func _mark_sabotaged_hand(events: Array) -> void:
	var local_id := str(_model.get("private_player_id", ""))
	if local_id.is_empty():
		return
	for event in events:
		if not event is Dictionary or StringName(event.get("kind", "")) != EventKinds.SABOTAGE_RESOLVED:
			continue
		var payload: Dictionary = event.get("payload", {})
		if (
			str(payload.get("target_player_id", "")) != local_id
			or not payload.has("card_changes") or not bool(payload.get("changed", true))
		):
			continue
		var ids: Array = payload.get("replacement_card_ids", [])
		if not payload.has("replacement_card_ids"):
			var changes: Array = payload.card_changes
			var locked := bool(payload.get("locked", false))
			ids = changes.filter(func(change: Dictionary) -> bool:
				return change.has("card_id") and (locked or change.get("before") != change.get("after"))
			).map(func(change: Dictionary) -> Variant: return change.card_id)
			if changes.any(func(change: Dictionary) -> bool: return not change.has("card_id")):
				ids = payload.get("card_ids", [])
		_phase_controls.mark_sabotaged_cards(ids)


func _render_phase_controls() -> void:
	var has_private_player := not str(_model.get("private_player_id", "")).is_empty()
	_phase_controls.visible = has_private_player
	$MatchScore.visible = has_private_player
	$SortControls.visible = has_private_player
	_position_cockpit()
	if not has_private_player:
		return
	_phase_controls.render(_model)
	var watching := bool(_model.get("watching", false))
	_phase_controls.set_inputs_locked(watching or bool(_model.get("frozen", false)))
	for button: Button in $SortControls.get_children():
		button.disabled = watching
	if watching:
		_refresh_sort_buttons()


func _position_cockpit() -> void:
	var view_scale := size / TableScenery.BASE
	var ui_scale := maxf(0.25, minf(view_scale.x, view_scale.y))
	var view_bounds := get_global_transform().affine_inverse() * get_viewport_rect()
	$AbilityHistory.offset_left = view_bounds.position.x
	_history_toggle.size = HISTORY_SCROLL_SIZE * ui_scale
	_history_toggle.position = HISTORY_SCROLL_CENTER * view_scale - $AbilityHistory.position - _history_toggle.size * 0.5
	_tomato_toggle.size = Vector2.ONE * 48.0 * ui_scale
	_piano_toggle.size = _tomato_toggle.size
	_align_tomato_toggle()
	var board := TableScenery.TABLE_RECT
	var felt := Rect2(board.position.x, board.position.y + 32.0, board.size.x, TableScenery.SCORE_BAR_TOP - board.position.y - 44.0)
	_board_pen.set_board(Rect2(felt.position * view_scale, felt.size * view_scale), ui_scale)
	var sort: Control = $SortControls
	var rank: Button = $SortControls/Rank
	_board_pen.controls.scale = Vector2.ONE * ui_scale
	_board_pen.controls.size = Vector2(238.0, 39.0)
	_board_pen.controls.position = sort.position + Vector2(
		(sort.size.x - _board_pen.controls.size.x * ui_scale) * 0.5, rank.position.y + rank.size.y + 9.0 * ui_scale
	)
	$MatchMenuDimmer.position = view_bounds.position
	$MatchMenuDimmer.size = view_bounds.size
	var table_light := get_global_transform() * (TableScenery.TABLE_RECT.get_center() * view_scale)
	for seat in [_top_seat, _left_seat, _right_seat, _bottom_seat]:
		seat.set_shadow_light(table_light)
	var tray := TableScenery.HAND_TRAY_RECT
	_phase_controls.position = Vector2(tray.position.x, TableScenery.COCKPIT_TOP) * view_scale
	if _bottom_seat.hand_submitted() and not str(_model.get("private_player_id", "")).is_empty():
		var score_area_top := TableScenery.SCORE_BAR_TOP * view_scale.y
		if _phase_controls.score_effects.visible:
			score_area_top = _phase_controls.position.y + _phase_controls.score_effects.position.y * ui_scale
		_position_submitted_portrait(score_area_top, ui_scale)
	_phase_controls.scale = Vector2.ONE * ui_scale
	_phase_controls.size = Vector2(tray.size.x * view_scale.x / ui_scale, 410)
	_phase_controls.position_start_keypads()
	_ability_panel.scale = Vector2.ONE * ui_scale
	_ability_panel.position = Vector2(size.x * 0.852, size.y * 0.765 - _ability_panel.size.y * ui_scale)
	var toggle: Button = $AbilityPanel/ToggleButton
	var drawer_top := -get_global_transform().origin.y
	var drawer_bottom := _ability_panel.position.y + (toggle.position.y - 8.0) * ui_scale
	var drawer_left := size.x * 0.844
	var drawer_right := (get_global_transform().affine_inverse() * get_viewport_rect().end).x
	var drawer_position := (Vector2(drawer_left, drawer_top) - _ability_panel.position) / ui_scale
	var drawer_size := Vector2(drawer_right - drawer_left, drawer_bottom - drawer_top) / ui_scale
	_ability_panel.set_drawer_bounds(Rect2(drawer_position, drawer_size))
	_position_right_portrait()


func _align_tomato_toggle() -> void:
	var right := _history_toggle.get_global_rect().end.x
	var top := _suit_clock.get_global_rect().position.y
	var top_right := get_global_transform().affine_inverse() * Vector2(right, top)
	_tomato_toggle.position = top_right - Vector2(_tomato_toggle.size.x, 0.0)
	var gap := PIANO_TOGGLE_GAP * _tomato_toggle.size.x / 48.0
	_piano_toggle.position = _tomato_toggle.position - Vector2(_piano_toggle.size.x + gap, 0)


func _update_tomato_toggle(enabled: bool) -> void:
	if enabled:
		_board_pen.disable_mode()
	_tomato_toggle.self_modulate = Color.WHITE if enabled else TOMATO_OFF_TINT
	_tomato_toggle.accessibility_name = "Turn tomato mode %s" % ("off" if enabled else "on")


func _update_piano_toggle(enabled: bool) -> void:
	_piano_toggle.self_modulate = Color.WHITE if enabled else TOMATO_OFF_TINT
	_piano_toggle.accessibility_name = "Close piano" if enabled else "Open piano"
	_piano_keyboard.visible = enabled and _piano_toggle.visible


func _refresh_piano_input() -> void:
	var blocked := _tutorial_paused or _match_modal_open() or _ability_focus.visible or bool(_model.get("frozen", false))
	_piano_toggle.disabled = blocked
	_piano_keyboard.accepts_notes = not blocked
	_piano_keyboard.mouse_filter = Control.MOUSE_FILTER_IGNORE if blocked else Control.MOUSE_FILTER_STOP


func _refresh_pen_input() -> void:
	var blocked := _tutorial_paused or _match_modal_open() or _ability_focus.visible or bool(_model.get("frozen", false))
	var player_id := StringName(_model.get("private_player_id", ""))
	var shown := _tomato_toggle.visible and not player_id.is_empty() and int(_model.get("phase", -1)) < GameTypes.Phase.COMPLETE
	_board_pen.configure(player_id, _pen_seat_index, shown, blocked)


func _on_pen_mode_selected(active: bool) -> void:
	if active and _tomato_toggle.button_pressed:
		_tomato_toggle.set_pressed_no_signal(false)
		_update_tomato_toggle(false)


func _pen_pointer_allowed(point: Vector2) -> bool:
	if (
		not _board_pen.contains(point) or _tutorial_paused or _match_modal_open()
		or _ability_focus.visible or bool(_model.get("frozen", false))
	):
		return false
	var hovered := get_viewport().gui_get_hovered_control()
	while hovered != null and hovered != self:
		if hovered is BaseButton or hovered is ScrollContainer:
			return false
		hovered = hovered.get_parent_control()
	return not _tomato_protected_rects().any(func(region: Rect2): return region.has_point(point))


func _position_submitted_portrait(score_bar_y: float, ui_scale: float) -> void:
	var center: Control = $Center
	var piles: Control = $Center/Piles
	var gap := 12.0 * ui_scale
	var available := maxf(score_bar_y - center.position.y - piles.position.y - piles.size.y - gap * 2.0, 1.0)
	var height: float = _bottom_seat.get_combined_minimum_size().y
	var portrait_scale := minf(0.78 * ui_scale, available / maxf(1.0, height))
	_bottom_seat.pivot_offset = Vector2(_bottom_seat.size.x * 0.5, 0)
	_bottom_seat.scale = Vector2.ONE * portrait_scale
	var layer: Control = $TableLayer
	var anchor_y: float = layer.position.y + layer.size.y * _bottom_seat.anchor_top
	_bottom_seat.offset_top = score_bar_y - gap - height * portrait_scale - anchor_y
	_bottom_seat.offset_bottom = _bottom_seat.offset_top + 53.0


func _on_sort_pressed(index: int) -> void:
	if _phase_controls.sort_hand(index):
		_selected_sort = index
	else:
		_card_audio.play(&"invalid")
	_refresh_sort_buttons()
	$PracticeCompanion.refresh_bubble()


func _clear_context_sort() -> void:
	_selected_sort = -1
	for i in 3:
		$SortControls.get_child(i).button_pressed = false
	_refresh_sort_buttons()


func _on_rank_sort_pressed() -> void:
	if not _phase_controls.toggle_rank_sort():
		_card_audio.play(&"invalid")
		return
	_refresh_sort_buttons()
	$PracticeCompanion.refresh_bubble()


func _refresh_sort_buttons() -> void:
	var layout: Dictionary = _model.get("watch_layout", {})
	var ascending: bool = layout.get("rank_ascending", _phase_controls.rank_sort_ascending())
	var selected_sort := int(layout.get("sort_context", -1 if _model.get("watching", false) else _selected_sort))
	var arrow := "↑" if ascending else "↓"
	var order := "low to high" if ascending else "high to low"
	$SortControls/Rank.text = "RANK " + arrow
	$SortControls/Rank.accessibility_name = "Sort by top-half rank, %s" % order
	for i in 3:
		var button: Button = $SortControls.get_child(i)
		button.set_pressed_no_signal(i == selected_sort)
		button.text = arrow if i == selected_sort else "↕"
		button.accessibility_name = "Sort with %s facing up, rank %s" % [_context_name(i), order]


func _render_abilities(entered_main_one: bool, refresh_history := true) -> void:
	var has_private_player := not str(_model.get("private_player_id", "")).is_empty()
	var phase := int(_model.get("phase", 0))
	var frozen := bool(_model.get("frozen", false))
	var watching := bool(_model.get("watching", false))
	var hand_locked := phase == GameTypes.Phase.HAND_PLAY and bool(_model.get("private_staging", {}).get("hand_locked", false))
	var required_discards := int(_model.get("required_ability_discards", 0)) if phase == GameTypes.Phase.END else 0
	_ability_panel.visible = has_private_player
	if has_private_player:
		_ability_panel.render(
			_model.get("private_abilities", []), phase,
			_model.get("ability_catalog", {}), watching or frozen or hand_locked, required_discards, watching
		)
		_ability_panel.set_play_status(_ability_play_status(phase, frozen, hand_locked))
		if watching:
			var layout: Dictionary = _model.get("watch_layout", {})
			var focus := StringName(_model.get("watch_focus", ""))
			var recording := bool(_model.get("recording", false))
			_ability_panel.set_watched_presentation(layout.get("ability_order", []), focus)
			_ability_panel.set_recorded_drawer(layout.get("tray_open") if recording else null)
			if recording and not layout.has("tray_open") and not _focused_ability().is_empty():
				_ability_panel.open_drawer()
			if recording:
				_render_recorded_targeting(layout)
		elif entered_main_one:
			_ability_panel.open_drawer()
	_discard_notice.visible = has_private_player and required_discards > 0
	if _discard_notice.visible:
		_discard_notice_title.text = "Select %d cards to keep" % _ability_panel.discard_keep_limit()
	if refresh_history:
		_render_ability_history()
	if not _active_ability.is_empty() and (
		not has_private_player or frozen or phase != _active_ability_phase
		or (not _ability_commit_pending and not _active_ability_still_legal())
	):
		if _targeting_overlay.visible:
			_targeting_overlay.cancel(&"interrupted")
		else:
			_clear_active_ability()
	_refresh_ability_focus()


func _render_recorded_targeting(layout: Dictionary) -> void:
	var ability := _focused_ability()
	var selection: Dictionary = layout.get("target_selection", {})
	if not ability.is_empty() and bool(layout.get("targeting", false)) and not selection.is_empty():
		_targeting_overlay.observe(
			ability.get("choice_schema", {}), _model.get("private_hand", []),
			_active_player_targets(int(ability.get("timing", -1)) == AbilityDefinition.Timing.SABOTAGE), selection
		)
		if _targeting_overlay.visible:
			return
	_targeting_overlay.stop_observing()
	_target_step = &""
	_eligible_seats.clear()
	_selected_seats.clear()
	_phase_controls.clear_targeting()


func _ability_play_status(phase: int, frozen: bool, hand_locked: bool) -> String:
	if frozen or phase not in [GameTypes.Phase.MAIN_1, GameTypes.Phase.HAND_PLAY, GameTypes.Phase.MAIN_2]:
		return ""
	if _model.get("private_abilities_disabled", false):
		return "Ability Seal blocks play for the rest of this round."
	if _model.get("private_abilities", []).is_empty():
		return ""
	if hand_locked:
		return "Hand submitted." if _model.get("watching", false) else "Submission locked. Undo Submit to use abilities."
	if _ability_panel.legal_ability_ids().is_empty():
		match phase:
			GameTypes.Phase.MAIN_1:
				return "Manipulation cards become playable in Hand Play."
			GameTypes.Phase.HAND_PLAY:
				return "Only Manipulation cards play in Hand Play."
			_:
				return "No abilities for Main Phase 2."
	return ""


func _render_ability_history() -> void:
	var player_names := {}
	for player: Dictionary in _model.get("players", []):
		var id := str(player.get("player_id", ""))
		player_names[id] = str(player.get("name", id))
	var catalog: Dictionary = _model.get("ability_catalog", {})
	var events: Array = _model.get("public_history", [])
	var items: Dictionary[int, Array] = {}
	for index in range(events.size() - 1, -1, -1):
		var event: Dictionary = events[index]
		var entry := _history_entry(event, player_names, catalog)
		if entry.is_empty():
			continue
		var round_number := int(event.get("payload", {}).get("round_number", event.get("round_number", 0)))
		var entries: Array = items.get_or_add(round_number, [])
		entries.append(entry)
	if items.is_empty():
		for played: Dictionary in _model.get("recent_public_abilities", []):
			var round_number := int(played.get("round_number", 0))
			var entries: Array = items.get_or_add(round_number, [])
			entries.append(_history_entry({"kind": "public_ability_played", "payload": played}, {}, catalog))
	if items.is_empty():
		items[0] = [["No public plays yet."]]
	if items == _history_items:
		return
	_history_items = items
	for child in _history_rows.get_children():
		_history_rows.remove_child(child)
		child.queue_free()
	var rounds := items.keys()
	rounds.sort()
	rounds.reverse()
	for round_number: int in rounds:
		var section := VBoxContainer.new()
		section.add_theme_constant_override("separation", 6)
		_history_rows.add_child(section)
		if round_number > 0:
			section.add_child(HSeparator.new())
			var heading := _history_label(section.get_theme_font("font", "Label"), 22, [
				_history_keyword("ROUND"), " ", _history_number(str(round_number)),
			])
			heading.name = "Heading"
			section.add_child(heading)
		for entry: Array in items[round_number]:
			section.add_child(_history_label(_phase_controls.score_font, 18, entry))


func _history_label(font: Font, font_size: int, parts: Array) -> RichTextLabel:
	var row := GameIcons.label(font, font_size, Color.WHITE)
	var plain_text := ""
	var has_icon := false
	for part: Variant in parts:
		if part is String:
			row.add_text(part)
			plain_text += part
			continue
		var text: String = part.text
		var icon: Texture2D = part.get("icon")
		plain_text += text
		if icon != null:
			row.add_image(icon, font_size, font_size)
			has_icon = true
		else:
			row.push_color(part.color)
			row.add_text(text)
			row.pop()
	if has_icon:
		row.accessibility_name = plain_text
	return row


func _history_keyword(text: String) -> Dictionary:
	return {"text": text, "color": GameIcons.RULE_EMPHASIS}


func _history_number(text: String) -> Dictionary:
	return {"text": text, "color": GameIcons.RULE_NUMBER_COLOR}


func _toggle_history() -> void:
	_history_drawer.visible = not _history_drawer.visible
	if _history_drawer.visible:
		_set_match_menu_open(false)
	_history_toggle.set_pressed_no_signal(_history_drawer.visible)


func _history_entry(event: Dictionary, names: Dictionary, catalog: Dictionary) -> Array:
	var payload: Dictionary = event.get("payload", {})
	var ability_id := str(payload.get("ability_id", "ability"))
	var player_id := str(payload.get("player_id", ""))
	var player_name := str(names.get(player_id, player_id))
	match str(event.get("kind", "")):
		"zetty_toggled":
			var action := "summon" if bool(payload.get("enabled", false)) else "dismiss"
			return [player_name, " used a ", _history_keyword("cheat code"), " to %s " % action, _history_keyword("Zetty"), "."]
		"public_ability_played":
			var source := str(payload.get("source_player_id", "?"))
			var target := str(payload.get("target_player_id", ""))
			var players := str(names.get(source, source))
			if not target.is_empty():
				players += " → %s" % str(names.get(target, target))
			return [_history_keyword(_history_ability_name(ability_id, catalog)), "  ·  ", players]
		"field_expired":
			return [_history_keyword(_history_ability_name(ability_id, catalog)), " ", _history_keyword("expired")]
		"context_changed", "context_advanced":
			var context := int(payload.get("context", 0))
			var context_part := _history_keyword(_context_name(context))
			context_part["icon"] = GameIcons.context(context)
			return [_history_keyword("Clock moved"), " to ", context_part]
		"hand_revealed":
			var revealed := [player_name, " "]
			if payload.get("cards", []).is_empty():
				revealed.append(_history_keyword("passed"))
			else:
				revealed.append_array([
					_history_keyword("revealed a hand"), " worth ",
					_history_number(str(int(payload.get("provisional_score", 0)))), " ",
					_history_keyword("provisional points"),
				])
			var separator := "  ·  "
			for id in payload.get("manipulation_ability_ids", []):
				revealed.append_array([separator, _history_keyword(_history_ability_name(str(id), catalog))])
				separator = ", "
			return revealed
		"round_finalized":
			var winner := str(payload.get("winner_id", ""))
			var result: Array
			if winner.is_empty():
				result = [_history_keyword("Tied round")]
			else:
				result = [str(names.get(winner, winner)), " ", _history_keyword("wins")]
				if payload.has("points_awarded"):
					result.append_array([
						"  ·  ", _history_number("+%d" % int(payload.points_awarded)), " ", _history_keyword("match points"),
					])
			var scores: Dictionary = payload.get("scores", {})
			var separator := "  ·  "
			for id in scores:
				result.append_array([separator, str(names.get(id, id)), " ", _history_number(str(int(scores[id])))])
				separator = ", "
			return result
	return []


func _history_ability_name(id: String, catalog: Dictionary) -> String:
	return str(catalog.get(id, {}).get("display_name", id.capitalize()))


func _render_connection_state() -> void:
	var connection: Dictionary = _model.get("connection_state", {})
	var status := str(connection.get("status", "connected"))
	if bool(_model.get("frozen", false)) or status == "reconnecting":
		var remaining := maxi(
			int(connection.get("deadline_msec", 0)) - int(connection.get("now_msec", _model.get("now_msec", 0))), 0
		)
		_connection_overlay.visible = true
		_connection_message.text = "Match paused while a player reconnects  ·  %.1fs remaining" % (remaining / 1000.0)
		_connection_action_button.visible = false
	elif status == "connected":
		_connection_overlay.visible = false
		_connection_action_button.visible = true


func show_connection_failure(reason: StringName) -> void:
	var states := {
		&"forfeit": ["You forfeited this match.", "RETURN TO LOBBY", &"lobby"],
		&"host_lost": ["The host connection was lost. Reconnect before your grace period expires.", "TRY RECONNECT", &"retry"],
		&"transport_send_failed": ["The host connection was interrupted.", "TRY RECONNECT", &"retry"],
		&"direct_connection_failed": ["The direct and relay routes could not establish a connection.", "TRY AGAIN", &"retry"],
		&"relay_unavailable": ["A direct route could not be established, and relay fallback was unavailable.", "TRY AGAIN", &"retry"],
		&"signaling_closed": ["The connection to the room service closed.", "TRY AGAIN", &"retry"],
		&"signaling_timeout": ["The room service did not respond.", "TRY AGAIN", &"retry"],
		&"signaling_connect_failed": ["Could not reach the room service.", "TRY AGAIN", &"retry"],
		&"reconnect_unavailable": ["Your seat is no longer available for reconnecting. The reconnect window may have expired.", "RETURN TO MENU", &"menu"],
		&"room_not_found": ["The room is no longer available.", "RETURN TO MENU", &"menu"],
		&"room_closed": ["This room was closed by the host.", "RETURN TO MENU", &"menu"],
		&"host_closed": ["This room was closed by the host.", "RETURN TO MENU", &"menu"],
	}
	var state: Array = states.get(reason, ["The match connection ended.", "RETURN TO MENU", &"menu"])
	_connection_overlay.visible = true
	_connection_message.text = state[0]
	_connection_action_button.text = state[1]
	_connection_action_button.visible = true
	_connection_action = state[2]
	_cancel_ability_focus()
	_phase_controls.set_inputs_locked(true)


func _on_ability_activated(copy_id: StringName, ability: Dictionary) -> void:
	if _targeting_overlay.visible or _ability_commit_pending:
		_card_audio.play(&"invalid")
		return
	_primed_copy_id = &""
	_primed_ability.clear()
	_active_copy_id = copy_id
	_active_ability = ability.duplicate(true)
	_active_ability_phase = int(_model.get("phase", -1))
	var timing := int(ability.get("timing", -1))
	_ability_panel.set_activating_copy(copy_id, timing == AbilityDefinition.Timing.HAND_SHAPE)
	var workflow: Dictionary = ability.get("choice_schema", {})
	if workflow.get("steps", []).is_empty():
		_ability_commit_pending = true
		_refresh_ability_focus()
		intent_requested.emit(&"play_public_ability", {"copy_id": str(copy_id), "target_player_id": ""})
		return
	var hand: Array = _model.get("private_hand", [])
	var targets := _active_player_targets(timing == AbilityDefinition.Timing.SABOTAGE)
	if (
		(timing == AbilityDefinition.Timing.HAND_MANIPULATION and hand.is_empty())
		or (timing in [AbilityDefinition.Timing.SABOTAGE, AbilityDefinition.Timing.HAND_SHAPE] and targets.is_empty())
	):
		_card_audio.play(&"invalid")
		_clear_active_ability()
		return
	_card_audio.play(&"select")
	_targeting_overlay.begin(workflow, hand, targets, true)
	if timing == AbilityDefinition.Timing.HAND_MANIPULATION:
		intent_requested.emit(&"stage_manipulation", {"copy_id": str(copy_id)})


func _on_ability_primed(copy_id: StringName, ability: Dictionary) -> void:
	_primed_copy_id = copy_id
	_primed_ability = ability.duplicate(true)
	_refresh_ability_focus()
	_publish_view_changes(true)


func _on_targeting_commit_requested(choices: Dictionary) -> void:
	var timing := int(_active_ability.get("timing", -1))
	_ability_commit_pending = true
	if timing == AbilityDefinition.Timing.HAND_MANIPULATION:
		var payload := {"choices": choices.duplicate(true)}
		_pending_manipulation_jokers = _phase_controls.manipulation_joker_choices(choices)
		if not _pending_manipulation_jokers.is_empty():
			payload["joker_choices"] = _pending_manipulation_jokers.duplicate(true)
		intent_requested.emit(&"commit_manipulation", payload)
	else:
		intent_requested.emit(&"play_public_ability", {
			"copy_id": str(_active_copy_id),
			"target_player_id": str(_single_choice(choices, "target_player_id", "")),
			"choices": choices.duplicate(true),
		})


func _active_player_targets(opponents_only := false) -> Array:
	var result: Array = []
	var private_id := str(_model.get("private_player_id", ""))
	for player in _model.get("players", []):
		if not player is Dictionary: continue
		if bool(player.get("spectator", false)) or not bool(player.get("active", false)) or bool(player.get("pending", false)):
			continue
		var player_id := str(player.get("player_id", ""))
		if opponents_only and (player_id == private_id or not bool(player.get("connected", true))):
			continue
		result.append({"player_id": player_id,
			"display_name": str(player.get("display_name", player.get("name", player_id)))})
	return result


func _on_targeting_selection_changed(kind: StringName, eligible: Array, selected: Array) -> void:
	_target_step = kind
	if kind == &"player":
		_eligible_seats = eligible
		_selected_seats = selected
	var chosen: Array = _targeting_overlay.hand_choice_values()
	if kind in [&"card", &"full_card", &"half_card"]:
		_phase_controls.set_targeting(kind, eligible, chosen)
	elif kind == &"half_index" and not chosen.is_empty():
		var card_id := str(chosen[0])
		var halves := eligible.map(func(index): return {"card_id": card_id, "half_index": index})
		for index in selected:
			chosen.append({"card_id": card_id, "half_index": index})
		_phase_controls.set_targeting(&"half_card", halves, chosen)
	elif not chosen.is_empty():
		_phase_controls.set_targeting(&"", [], chosen)
	else:
		_phase_controls.clear_targeting()
	_refresh_ability_focus()
	_publish_view_changes(true)


func _on_targeting_closed(reason: StringName) -> void:
	if reason == &"committed":
		_refresh_ability_focus()
		return
	var cancels_manipulation := (
		reason == &"cancelled" and int(_active_ability.get("timing", -1)) == AbilityDefinition.Timing.HAND_MANIPULATION
	)
	_clear_active_ability()
	if reason == &"cancelled":
		_card_audio.play(&"unprime")
	if cancels_manipulation:
		intent_requested.emit(&"cancel_manipulation", {})


func _on_half_target_requested(card_id: StringName, half_index: int) -> void:
	if _target_step == &"half_index":
		_targeting_overlay.select_value(half_index)
	else:
		_targeting_overlay.select_value({"card_id": str(card_id), "half_index": half_index})


func _on_seat_target_requested(player_id: String) -> void:
	if _target_step == &"player" and _targeting_overlay.visible and player_id in _eligible_seats:
		_targeting_overlay.select_value(player_id)


func _on_self_target_requested(copy_id: StringName) -> void:
	if copy_id == _active_copy_id:
		_on_seat_target_requested(str(_model.get("private_player_id", "")))


func _cancel_ability_focus() -> void:
	if _targeting_overlay.visible:
		_targeting_overlay.cancel()
	else:
		_ability_panel.clear_primed_ability()


func _on_connection_action_pressed() -> void:
	connection_action_requested.emit(_connection_action)


func _active_ability_still_legal() -> bool:
	return (
		not _active_copy_id.is_empty() and _active_copy_id in _ability_panel.legal_ability_ids()
		and not _ability_panel.inputs_locked()
		and _active_ability_phase == int(_model.get("phase", -1))
	)


func _single_choice(choices: Dictionary, key: String, fallback: Variant) -> Variant:
	var values: Array = choices.get(key, [])
	return values[0] if not values.is_empty() else fallback


func _clear_active_ability() -> void:
	_active_copy_id = &""
	_active_ability.clear()
	_active_ability_phase = -1
	_ability_commit_pending = false
	_target_step = &""
	_eligible_seats.clear()
	_selected_seats.clear()
	_ability_panel.set_activating_copy(&"")
	_phase_controls.clear_targeting()
	_refresh_ability_focus()
	_publish_view_changes(true)


func _refresh_ability_focus() -> void:
	var ability := _focused_ability()
	_phase_instruction.text = ""
	if _active_ability.is_empty() and not _primed_ability.is_empty():
		_phase_instruction.text = "Left-click the highlighted ability to play it."
	_phase_instruction.visible = (
		not _phase_instruction.text.is_empty() and not str(_model.get("private_player_id", "")).is_empty()
		and not bool(_model.get("watching", false))
		and int(_model.get("phase", 0)) in [GameTypes.Phase.MAIN_1, GameTypes.Phase.HAND_PLAY, GameTypes.Phase.MAIN_2]
	)
	var timing := int(ability.get("timing", -1))
	var has_focus := not ability.is_empty() and not bool(_model.get("frozen", false))
	_phase_controls.set_ability_focus_held(has_focus)
	var selects_player := has_focus and _target_step == &"player" and _targeting_overlay.visible
	var eligible: Array = []
	if has_focus and timing in [AbilityDefinition.Timing.SABOTAGE, AbilityDefinition.Timing.HAND_SHAPE]:
		for target in _active_player_targets(timing == AbilityDefinition.Timing.SABOTAGE):
			if selects_player and target.player_id in _eligible_seats:
				eligible.append(target.player_id)
			elif not selects_player and (_selected_seats.is_empty() or target.player_id in _selected_seats):
				eligible.append(target.player_id)
	for seat in [_top_seat, _left_seat, _right_seat]:
		var player_id: String = seat.player_id()
		seat.set_ability_target(
			player_id in eligible, player_id in _selected_seats, selects_player and not bool(_model.get("watching", false))
		)
	_ability_panel.set_target_behind_drawer(
		timing == AbilityDefinition.Timing.SABOTAGE and selects_player and _right_seat.is_ability_target()
	)
	_position_right_portrait()
	_ability_focus.visible = has_focus or _ability_panel.discard_focus_rect().has_area()
	if _ability_focus.visible:
		_update_focus_regions()


func _position_right_portrait() -> void:
	var shift := 0.0
	if (
		int(_focused_ability().get("timing", -1)) == AbilityDefinition.Timing.HAND_SHAPE
		and _targeting_overlay.visible and _target_step == &"player" and _right_seat.is_ability_target()
	):
		# Keep the primed card in its slot while leaving room to click the portrait.
		var drawer := _ability_panel.open_drawer_rect()
		var portrait: Rect2 = _right_seat.ability_target_rect()
		var scale_x: float = $TableLayer.get_global_transform().x.length()
		portrait.position.x += _right_target_shift * scale_x
		if drawer.intersects(portrait):
			shift = (portrait.end.x - drawer.position.x) / scale_x + RIGHT_TARGET_DRAWER_GAP
	_right_seat.position.x += _right_target_shift - shift
	_right_target_shift = shift


func _update_focus_regions() -> void:
	if _ability_focus.size.x <= 0.0 or _ability_focus.size.y <= 0.0:
		return
	var ability := _focused_ability()
	var copy_id := StringName(_model.get("watch_focus", _active_copy_id if not _active_copy_id.is_empty() else _primed_copy_id))
	var regions: Array[Rect2] = [_ability_panel.ability_focus_rect(copy_id), _ability_panel.discard_focus_rect()]
	if _model.get("is_tutorial", false):
		var live_score: Control = _phase_controls.get_node("HandPlayControls/Preview")
		if live_score.is_visible_in_tree():
			regions.append(live_score.get_global_rect().grow(5.0))
		if $RoundReveal.is_presenting_score():
			regions.append($RoundReveal.get_global_rect().grow(5.0))
		if _model.get("tutorial", {}).get("spotlight", &"") in [&"clock", &"suit_clock"]:
			regions.append(_suit_clock.get_global_rect().grow(5.0))
	match int(ability.get("timing", -1)):
		AbilityDefinition.Timing.HAND_MANIPULATION:
			regions.append(_phase_controls.hand_focus_rect())
		AbilityDefinition.Timing.FIELD:
			var clock_effect := (
				str(ability.get("effect_id", "")) in ["context_jump", "reverse_direction"]
				or str(ability.get("field_rule", "")) == "additional_context"
			)
			var scenery: TableScenery = $TableScenery
			var view_scale := scenery.size / TableScenery.BASE
			var board := TableScenery.TABLE_RECT
			var bounds: Rect2 = scenery.clock_rect() if clock_effect else Rect2(
				board.position * view_scale, board.size * view_scale
			)
			regions.append(scenery.get_global_transform() * bounds)
		AbilityDefinition.Timing.HAND_SHAPE, AbilityDefinition.Timing.SABOTAGE:
			for seat in [_top_seat, _left_seat, _right_seat]:
				if seat.is_ability_target():
					regions.append(seat.ability_target_rect())
	var to_local := _ability_focus.get_global_transform().affine_inverse()
	var rects := PackedVector4Array()
	for region in regions:
		if not region.has_area() or rects.size() >= MAX_FOCUS_REGIONS:
			continue
		var local := to_local * region
		var start := local.position / _ability_focus.size
		var end := local.end / _ability_focus.size
		rects.append(Vector4(start.x, start.y, end.x, end.y))
	var region_count := rects.size()
	rects.resize(MAX_FOCUS_REGIONS)
	if rects != _focus_regions:
		_focus_regions = rects
		_focus_material.set_shader_parameter("focus_regions", rects)
		_focus_material.set_shader_parameter("region_count", region_count)


func _focused_ability() -> Dictionary:
	return _model.get("watch_ability", _active_ability if not _active_ability.is_empty() else _primed_ability)


func _on_phase_intent_requested(kind: StringName, payload: Dictionary) -> void:
	if not bool(_model.get("watching", false)):
		intent_requested.emit(kind, payload.duplicate(true))


func _request_for(requests: Dictionary, player: Dictionary) -> Dictionary:
	if player.is_empty():
		return {}
	var request: Variant = requests.get(str(player.get("player_id", "")), {})
	return request if request is Dictionary else {}


func _progress_player() -> Dictionary:
	var private_id := str(_model.get("private_player_id", ""))
	var first_active: Dictionary = {}
	for player in _model.get("players", []):
		if not player is Dictionary or bool(player.get("spectator", false)):
			continue
		if first_active.is_empty():
			first_active = player
		if str(player.get("player_id", "")) == private_id:
			return player
	return first_active


func _lobby_setting(key: String, fallback: Variant) -> Variant:
	var settings: Dictionary = _model.get("lobby_settings", {})
	return settings.get(key, fallback)


func _context_name(index: int) -> String:
	return GameTypes.context_name(index)
