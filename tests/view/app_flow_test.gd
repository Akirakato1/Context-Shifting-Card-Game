extends "res://tests/test_case.gd"

const APP_PATH := "res://src/view/app/app_root.tscn"
const GameTypes = preload("res://src/core/common/game_types.gd")
const AbilityCatalog := preload("res://src/core/abilities/ability_catalog.gd")
const AbilityState := preload("res://src/core/abilities/ability_state.gd")
const GameplayPreferences := preload("res://src/view/app/gameplay_preferences.gd")
const NetworkDiagnostics := preload("res://src/network/network_diagnostics.gd")


class FakeSession extends RefCounted:
	signal snapshot_applied(snapshot: Dictionary, sequence: int)
	signal events_applied(events: Array, sequence: int)
	signal command_result_received(request_message_id: String, result: Dictionary)
	signal session_failed(reason: String)

	var submissions: Array[Dictionary] = []
	var start_calls := 0
	var retry_result := OK
	var closed := false

	func submit_command(message_id: String, command: Dictionary) -> Error:
		submissions.append({"message_id": message_id, "command": command.duplicate(true)})
		return OK

	func poll() -> void:
		pass

	func start_match() -> Error:
		start_calls += 1
		return OK

	func retry_connection() -> Error:
		return retry_result

	func close() -> void:
		closed = true


func test_app_closes_an_active_session_when_it_leaves_the_tree() -> void:
	var app = await _mount_app()
	var session := FakeSession.new()
	app.bind_session(session)
	await _unmount(app)
	assert_true(session.closed)


func test_hosted_easter_egg_recognizes_the_complete_key_sequence() -> void:
	var app = await _mount_app()
	var session := FakeSession.new()
	app.bind_session(session)
	var model := _match_model()
	model["screen_id"] = "match"
	model["can_toggle_zetty"] = true
	app.present_state(model)
	var table: Control = app.get_node("SafeArea/ScreenHost/MatchScreen")
	var sequence := [KEY_Z, KEY_E, KEY_T, KEY_T, KEY_Y, KEY_O, KEY_N, KEY_E, KEY_G, KEY_A, KEY_I]
	for key in [KEY_Z, KEY_E, KEY_Q] + sequence.slice(0, -1):
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = true
		app.get_viewport().push_input(event)
	assert_true(session.submissions.is_empty())
	var final_key := InputEventKey.new()
	final_key.keycode = KEY_I
	final_key.pressed = true
	app.get_viewport().push_input(final_key)
	assert_eq(session.submissions.size(), 1)
	if not session.submissions.is_empty():
		assert_eq(session.submissions[0].command.kind, "toggle_zetty")
	assert_false(table.get_node("PracticeCompanion").visible, "Wait for the authoritative toggle")
	session.events_applied.emit([{"kind": "zetty_toggled", "payload": {"player_id": "p1", "enabled": true}}], 1)
	model["local_zetty_enabled"] = true
	session.snapshot_applied.emit(model, 1)
	assert_true(table.get_node("PracticeCompanion").visible)
	var notice := table.get_node_or_null("ZettyNotice") as Control
	assert_true(notice != null and notice.visible)
	if notice != null:
		assert_true(str(notice.get_node("Message").text).contains("Mira"))
	await _unmount(app)


func test_last_place_zetty_hint_survives_lobby_changes_and_app_restarts() -> void:
	var path := "user://shift-test-zetty-history-%d.cfg" % Time.get_ticks_usec()
	var app = load(APP_PATH).instantiate()
	app.gameplay_preferences = GameplayPreferences.new(path)
	Engine.get_main_loop().root.add_child(app)
	var finish := {
		"phase": GameTypes.Phase.COMPLETE, "room_code": "ABC234",
		"private_player_id": "guest", "winner_id": "host",
		"players": [
			{"player_id": "host", "name": "Host", "match_score": 1000},
			{"player_id": "guest", "name": "Guest", "match_score": 20},
		],
	}
	var hint_path := "SafeArea/ScreenHost/ResultsScreen/ZettyHint"
	app.present_state(finish)
	assert_false(app.get_node(hint_path).visible)
	assert_false(FileAccess.file_exists(path), "An ineligible result does not save the hint")
	finish["show_last_place_zetty_hint"] = true
	app.present_state(finish)
	assert_true(app.get_node(hint_path).visible)
	app.present_state(finish.duplicate(true))
	assert_true(app.get_node(hint_path).visible, "A refreshed result keeps the first hint open")
	var saved := FileAccess.file_exists(path)
	assert_true(saved, "Showing the hint saves a local record")

	app.show_screen(&"menu")
	finish.room_code = "XYZ678"
	finish.private_player_id = "returning-player"
	finish.players[1].player_id = finish.private_player_id
	app.present_state(finish)
	assert_false(app.get_node(hint_path).visible, "The next lobby does not repeat the hint")
	await _unmount(app)

	app = load(APP_PATH).instantiate()
	app.gameplay_preferences = GameplayPreferences.new(path)
	Engine.get_main_loop().root.add_child(app)
	app.present_state(finish)
	assert_false(app.get_node(hint_path).visible, "Reloading the app preserves the record")
	await _unmount(app)

	if saved:
		assert_eq(DirAccess.remove_absolute(ProjectSettings.globalize_path(path)), OK)
	app = load(APP_PATH).instantiate()
	app.gameplay_preferences = GameplayPreferences.new(path)
	Engine.get_main_loop().root.add_child(app)
	app.present_state(finish)
	assert_true(app.get_node(hint_path).visible, "Clearing local data allows the hint to return")
	await _unmount(app)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_menu_opens_separate_create_and_join_forms_and_returns() -> void:
	var app = await _mount_app()
	var host: Control = app.get_node("SafeArea/ScreenHost")
	var button := host.get_node_or_null("MainMenuScreen/Content/CreateLobbyButton") as Button
	assert_true(button != null, "The main menu must expose Create Lobby")
	if button != null:
		assert_false(button.has_focus(), "Create Lobby has no focus outline on startup")
		var tab := InputEventKey.new()
		tab.keycode = KEY_TAB
		tab.pressed = true
		app.get_viewport().push_input(tab)
		assert_eq(app.get_viewport().gui_get_focus_owner(), button, "Tab still reaches Create Lobby")
		button.pressed.emit()
		assert_eq(app.current_screen_id(), &"create_lobby")
		assert_true(host.get_child(0).get_node("Content/PlayerName").visible)
		assert_true(host.get_child(0).get_node("Content/PlayerName").has_focus())
		assert_false(host.get_child(0).get_node("Content/JoinPanel").visible)
		var picker: Control = host.get_child(0).get_node("Content/AvatarPicker")
		assert_true(picker.is_visible_in_tree())
		var choices := picker.get_node("Choices") as GridContainer
		assert_true(choices != null, "The avatar picker uses a two-row grid")
		if choices != null:
			assert_eq(choices.columns, 7)
		var portraits := {
			"avatar_6": "avatar_6_front.png",
			"avatar_9": "avatar_9_front.png", "avatar_10": "avatar_10_front.png",
			"avatar_11": "avatar_11_front.png", "avatar_12": "avatar_12_front.png",
			"avatar_13": "avatar_13_front.png", "avatar_14": "avatar_14_front.png",
			"avatar_15": "avatar_15_front.png",
		}
		assert_eq(choices.get_child_count(), GameTypes.AVATAR_IDS.size())
		assert_false(choices.has_node("avatar_7"))
		for id: String in portraits:
			var avatar := picker.get_node_or_null("Choices/" + id) as Button
			assert_true(avatar != null, "%s is selectable" % id)
			if avatar != null:
				assert_eq(avatar.icon.resource_path.get_file(), portraits[id])
				assert_eq(avatar.tooltip_text, "")
		var mocha := picker.get_node_or_null("Choices/avatar_15") as Button
		if mocha != null:
			assert_eq(mocha.accessibility_name, "Mocha")
			mocha.pressed.emit()
		assert_eq(host.get_child(0).avatar_id(), "avatar_15")
		var back: Button = host.get_child(0).get_node("Content/BackButton")
		back.pressed.emit()
		assert_eq(app.current_screen_id(), &"menu")
		host.get_child(0).get_node("Content/JoinLobbyButton").pressed.emit()
		assert_eq(app.current_screen_id(), &"join_lobby")
		assert_true(host.get_child(0).get_node("Content/JoinPanel").visible)
		assert_false(host.get_child(0).get_node("Content/HostButton").visible)
		var selected := host.get_child(0).get_node_or_null("Content/AvatarPicker/Choices/avatar_15") as Button
		assert_true(selected != null and selected.button_pressed)
	await _unmount(app)


func test_avatar_picker_combines_mascot_frames_and_labels_portraits() -> void:
	var app = await _mount_app()
	var menu: Control = app.get_node("SafeArea/ScreenHost/MainMenuScreen")
	menu.set_page(&"create_lobby", "Guest", "avatar_8_2")
	var choices := menu.get_node("Content/AvatarPicker/Choices") as GridContainer
	assert_false(choices.has_node("avatar_8_2"))
	assert_eq(choices.get_node("avatar_3").accessibility_name, "John Smith")
	assert_eq(choices.get_node("avatar_5").accessibility_name, "Traveler")
	assert_eq(choices.get_node("avatar_9").accessibility_name, "Max Planck")
	var glorpicus := choices.get_node_or_null("avatar_12") as Button
	assert_true(glorpicus != null and glorpicus.accessibility_name == "Glorpicus")
	assert_eq(choices.get_node("avatar_14").accessibility_name, "Leibniz")
	assert_eq(menu.avatar_id(), "avatar_8")
	var mascot := choices.get_node("avatar_8") as Button
	assert_true(mascot.button_pressed)
	assert_eq(mascot.accessibility_name, "Aldoro Einstein")
	var animation := mascot.icon as AnimatedTexture
	assert_true(animation != null, "The shared Mascot portrait should animate")
	if animation != null:
		assert_eq(animation.frames, 2)
		assert_false(animation.one_shot)
		assert_false(animation.pause)
		var frames := ["avatar_8_1.png", "avatar_8_2.png"]
		for index in frames.size():
			assert_eq(animation.get_frame_texture(index).resource_path.get_file(), frames[index])
			assert_true(is_equal_approx(animation.get_frame_duration(index) / animation.speed_scale, 0.2))
		var catalog := preload("res://src/view/common/avatar_catalog.gd")
		assert_eq(catalog.seat_texture("avatar_8", &"left"), animation)
		assert_eq(catalog.front_texture("avatar_8_2"), animation)
	menu.set_page(&"create_lobby", "Guest", "avatar_7")
	assert_eq(menu.avatar_id(), GameTypes.default_avatar_id(0))
	assert_true(choices.get_node(GameTypes.default_avatar_id(0)).button_pressed)
	await _unmount(app)


func test_main_menu_credits_open_and_close_from_the_corner() -> void:
	var app = await _mount_app()
	var menu: Control = app.get_node("SafeArea/ScreenHost/MainMenuScreen")
	var credits := menu.get_node_or_null("CreditsButton") as Button
	assert_true(credits != null, "The main menu exposes Credits")
	if credits != null:
		assert_true(credits.get_rect().get_center().x > menu.size.x / 2.0)
		assert_true(credits.get_rect().get_center().y > menu.size.y / 2.0)
		credits.pressed.emit()
		var dialog := credits.get_node("CreditsDialog") as AcceptDialog
		assert_true(dialog.visible)
		var attribution := dialog.get_node("Margin/Attribution") as RichTextLabel
		for name in ["anarchira", "akts625", "Willosuna", "JDSherbert", "Michael W. Moss", "The Epic Hero", "Serjo De Lua"]:
			assert_true(name in attribution.text, "Credits include %s" % name)
		var sound_credits := {
			"funkysandwich": "https://freesound.org/people/funkysandwich/sounds/871034/",
			"ldezem": "https://freesound.org/people/ldezem/sounds/386174/",
			"Ranne Madsen": "https://freesound.org/people/RanneM/sounds/475557/",
			"Jacco18": "https://freesound.org/people/Jacco18/sounds/419023/",
		}
		for creator: String in sound_credits:
			assert_true(creator in attribution.text and sound_credits[creator] in attribution.text,
				"Credits link to the sound by %s" % creator)
		assert_true(attribution.text.contains("https://www.youtube.com/@KeysofMoonMusic"))
		dialog.get_ok_button().pressed.emit()
		assert_false(dialog.visible)
		menu.get_node("Content/CreateLobbyButton").pressed.emit()
		assert_false(credits.is_visible_in_tree())
	await _unmount(app)


func test_background_music_loops_on_the_music_bus_across_screens() -> void:
	var app = await _mount_app()
	var player := app.get_node_or_null("BackgroundMusic") as AudioStreamPlayer
	assert_true(player != null, "The soundtrack belongs to the app so it continues across screens")
	if player != null:
		assert_eq(player.bus, &"Music")
		var track := player.stream as AudioStreamMP3
		assert_true(track != null and track.loop)
		if track != null:
			assert_eq(track.resource_path.get_file(), "the_epic_hero.mp3")
		assert_true(player.playing)
		app.show_screen(&"lobby")
		assert_eq(app.get_node_or_null("BackgroundMusic"), player)
		assert_true(player.playing)
	await _unmount(app)


func test_app_uses_cursor_art_with_precise_small_hotspots() -> void:
	var app = await _mount_app()
	var cursors: Resource = app.cursor_artwork
	var expected := {
		"pointer": ["cursor_default.png", Vector2(25, 36), Vector2(0, 0)],
		"hover": ["cursor_select.png", Vector2(32, 36), Vector2(2, 0)],
		"target": ["cursor_target.png", Vector2(36, 36), Vector2(18, 18)],
	}
	for name: String in expected:
		var texture: Texture2D = cursors.get(name + "_texture")
		assert_true(texture != null, "The %s cursor has artwork" % name)
		if texture == null:
			continue
		assert_eq(texture.resource_path.get_file(), expected[name][0])
		var pixels: Array = cursors.call("_cursor_pixels", texture, cursors.get(name + "_hotspot"))
		assert_eq(pixels[0].get_size(), expected[name][1])
		assert_eq(pixels[1], expected[name][2])
	assert_eq(cursors.get("drag_texture"), cursors.get("hover_texture"))
	assert_eq(cursors.get("drop_texture"), cursors.get("hover_texture"))
	var button: Button = app.get_node("SafeArea/ScreenHost/MainMenuScreen/Content/CreateLobbyButton")
	assert_eq(button.mouse_default_cursor_shape, Control.CURSOR_POINTING_HAND)
	await _unmount(app)


func test_general_settings_opens_and_closes_without_replacing_the_menu() -> void:
	var app = await _mount_app()
	var host: Control = app.get_node("SafeArea/ScreenHost")
	var menu := host.get_child(0)
	var button := menu.get_node_or_null("Content/SettingsButton") as Button
	assert_true(button != null, "The main menu must expose Settings")
	if button != null:
		var menu_art := button.get_theme_stylebox("normal") as StyleBoxTexture
		assert_true(menu_art != null and menu_art.texture.resource_path.get_file() == "button_4.png")
		button.pressed.emit()
		assert_eq(host.get_child(0), menu)
		var settings := host.get_node_or_null("GeneralSettingsScreen")
		assert_true(settings != null)
		if settings != null:
			for path in ["Content/Modes", "Content/DrawSpeed"]:
				var dropdown := settings.get_node(path) as OptionButton
				assert_true(dropdown.get_theme_stylebox("normal") is StyleBoxFlat)
				assert_eq(dropdown.get_theme_stylebox("normal").content_margin_left, 12.0)
				assert_true(dropdown.get_theme_stylebox("pressed") is StyleBoxFlat)
			for path in ["Content/Hotkeys/Heading/Reset", "Content/BackButton"]:
				var control := settings.get_node(path) as Button
				var art := control.get_theme_stylebox("normal") as StyleBoxTexture
				assert_true(art != null and art.texture.resource_path.get_file() == "button_4.png")
			settings.get_node("Content/BackButton").pressed.emit()
			assert_eq(host.get_child_count(), 1)
	await _unmount(app)


func test_general_settings_update_match_speed_and_save_audio_levels() -> void:
	var path := "res://src/view/app/gameplay_preferences.gd"
	if not ResourceLoader.exists(path):
		assert_true(false, "Gameplay preferences need to survive app restarts")
		return
	var preference_script := load(path)
	var saved := "user://shift-test-gameplay-%d.cfg" % Time.get_ticks_usec()
	var prefs = preference_script.new(saved)
	var app = load(APP_PATH).instantiate()
	app.gameplay_preferences = prefs
	Engine.get_main_loop().root.add_child(app)
	app.show_screen(&"match", _match_model())
	var host: Control = app.get_node("SafeArea/ScreenHost")
	var table := host.get_child(0)
	table.settings_requested.emit()
	var settings: Control = host.get_node("GeneralSettingsScreen")
	var speed: OptionButton = settings.get_node("Content/DrawSpeed")
	assert_eq(speed.get_item_text(speed.get_selected()), "1.0×")
	speed.select(speed.get_item_index(2))
	speed.item_selected.emit(speed.get_selected())
	var ambient: HSlider = settings.get_node("Content/Ambient/Slider")
	var effects: HSlider = settings.get_node("Content/SoundEffects/Slider")
	var music: HSlider = settings.get_node("Content/Music/Slider")
	var widgets := settings.get_node_or_null("Content/WidgetSounds/Slider") as HSlider
	assert_true(widgets != null, "The settings menu has a volume slider for widgets")
	if widgets == null:
		await _unmount(app)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(saved))
		return
	assert_eq(widgets.value, 100.0)
	ambient.value = 0
	effects.value = 50
	music.value = 25
	widgets.value = 35

	var ambient_bus := AudioServer.get_bus_index(&"Ambient")
	var effects_bus := AudioServer.get_bus_index(&"Sound Effects")
	var music_bus := AudioServer.get_bus_index(&"Music")
	var widgets_bus := AudioServer.get_bus_index(&"Widgets")
	assert_true(AudioServer.is_bus_mute(ambient_bus))
	assert_true(is_equal_approx(AudioServer.get_bus_volume_db(effects_bus), linear_to_db(0.5)))
	assert_true(is_equal_approx(AudioServer.get_bus_volume_db(music_bus), linear_to_db(0.25)))
	assert_true(is_equal_approx(AudioServer.get_bus_volume_db(widgets_bus), linear_to_db(0.35)))
	assert_eq(table.get_node("DrawAnimation").get("playback_speed"), 2.0)
	var restored = preference_script.new(saved)
	assert_eq(restored.draw_speed, 2)
	assert_eq(restored.volume(&"Ambient"), 0)
	assert_eq(restored.volume(&"Sound Effects"), 50)
	assert_eq(restored.volume(&"Music"), 25)
	assert_eq(restored.volume(&"Widgets"), 35)
	await _unmount(app)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(saved))
	preference_script.new(saved).apply_audio()


func test_app_starts_on_menu_and_can_present_each_mock_screen() -> void:
	var app = await _mount_app()
	if app == null:
		return
	assert_eq(app.current_screen_id(), &"menu")
	assert_eq(app.get_node("SafeArea/ScreenHost").get_child(0).name, "MainMenuScreen")

	app.show_screen(&"lobby", _lobby_model())
	assert_eq(app.current_screen_id(), &"lobby")
	assert_eq(app.get_node("SafeArea/ScreenHost").get_child(0).get_node("Layout/Header/RoomCode").text, "ROOM  ABC234")

	app.show_screen(&"match", _match_model())
	assert_eq(app.current_screen_id(), &"match")
	assert_eq(app.get_node("SafeArea/ScreenHost").get_child(0).get_node("RoundBadge/Phase").text, "ROUND 1")

	var complete := _match_model()
	complete["match_complete"] = true
	complete["phase"] = GameTypes.Phase.COMPLETE
	complete["winner_id"] = "p1"
	complete["end_reason"] = "victory_target"
	complete["room_code"] = "ABC234"
	complete["is_host"] = true
	app.present_state(complete)
	assert_eq(app.current_screen_id(), &"results")
	assert_eq(app.get_node("SafeArea/ScreenHost").get_child(0).get_node("Layout/Title").text, "MIRA WINS")
	await _unmount(app)


func test_practice_button_opens_setup_then_starts_the_configured_match() -> void:
	var app = await _mount_app()
	var host: Control = app.get_node("SafeArea/ScreenHost")
	host.get_child(0).get_node("Content/PracticeButton").pressed.emit()
	assert_eq(app.current_screen_id(), &"lobby")
	if app.current_screen_id() != &"lobby":
		await _unmount(app)
		return
	var lobby := host.get_child(0)
	var initial: Dictionary = app.presentation_state.private_state()
	assert_true(initial.is_practice)
	assert_eq(initial.players.size(), 4)
	var names: Dictionary = {}
	var bots: Dictionary = {}
	for player: Dictionary in initial.players:
		assert_false(names.has(player.name))
		names[player.name] = true
		if player.get("is_bot", false):
			assert_false(bots.has(player.player_id))
			bots[player.player_id] = player.name
	assert_eq(bots.size(), 3)
	var difficulty := lobby.find_child("BotDifficulty", true, false) as OptionButton
	var remove := lobby.find_child("RemoveBotButton", true, false) as Button
	var add := lobby.find_child("AddBotButton", true, false) as Button
	assert_true(difficulty != null and remove != null and add != null)
	if difficulty == null or remove == null or add == null:
		await _unmount(app)
		return
	difficulty.item_selected.emit(2)
	var updated: Dictionary = app.presentation_state.private_state()
	assert_true(updated.players.any(func(player: Dictionary): return player.get("bot_difficulty") == 2))
	assert_true(add.disabled)
	# Each accepted edit rerenders the roster with new controls.
	lobby.find_children("RemoveBotButton", "Button", true, false)[1].pressed.emit()
	assert_eq(app.presentation_state.private_state().players.size(), 3)
	assert_false(add.disabled)
	add.pressed.emit()
	var configured: Dictionary = app.presentation_state.private_state()
	assert_eq(configured.players.size(), 4)
	var opponent_names: Array = []
	for player: Dictionary in configured.players:
		if player.get("is_bot", false):
			opponent_names.append(player.name)
	lobby.get_node("Layout/Footer/StartButton").pressed.emit()
	assert_eq(app.current_screen_id(), &"match")
	if app.current_screen_id() == &"match":
		var table := host.get_child(0)
		assert_true(app.presentation_state.private_state().is_practice)
		for seat_name in ["TopSeat", "LeftSeat", "RightSeat"]:
			assert_true(table.get_node("TableLayer/%s/Info/Name" % seat_name).text in opponent_names)
		table.settings_requested.emit()
		assert_eq(host.get_child(0), table)
		assert_true(host.has_node("GeneralSettingsScreen"))
		host.get_node("GeneralSettingsScreen/Content/BackButton").pressed.emit()
		table.leave_requested.emit()
		assert_eq(app.current_screen_id(), &"menu")
		assert_false(host.has_node("GeneralSettingsScreen"))
	await _unmount(app)


func test_practice_results_return_to_setup_or_rematch_with_the_same_configuration() -> void:
	var app = await _mount_app()
	var host: Control = app.get_node("SafeArea/ScreenHost")
	host.get_child(0).get_node("Content/PracticeButton").pressed.emit()
	assert_eq(app.current_screen_id(), &"lobby")
	if app.current_screen_id() != &"lobby":
		await _unmount(app)
		return
	var lobby := host.get_child(0)
	lobby.get_node("Layout/Body/Settings/VictoryTarget").value = 5
	lobby.find_child("BotDifficulty", true, false).item_selected.emit(2)
	var configured := _bot_difficulties(app.presentation_state.private_state())
	assert_true(2 in configured.values())
	var before: Array = app.presentation_state.private_state().players
	var original_avatar := str(before[0].avatar_id)
	var chosen_avatar := str(before[1].avatar_id)
	var picker := lobby.find_child("PlayerAvatar", true, false) as MenuButton
	assert_true(picker != null, "The player can choose their own portrait from the Practice roster")
	if picker != null:
		var popup := picker.get_popup()
		assert_eq(popup.item_count, GameTypes.AVATAR_IDS.size())
		popup.id_pressed.emit(GameTypes.AVATAR_IDS.find(chosen_avatar))
	var avatars: Array = app.presentation_state.private_state().players
	assert_eq(avatars[0].avatar_id, chosen_avatar)
	assert_eq(avatars[1].avatar_id, original_avatar, "Choosing an occupied avatar swaps it with the bot")
	lobby.get_node("Layout/Footer/StartButton").pressed.emit()
	assert_eq(app.presentation_state.private_state().players[0].avatar_id, chosen_avatar)
	var session: Variant = app.get("_session")
	_complete_practice_match(session)
	assert_eq(app.current_screen_id(), &"results")
	host.get_node("ResultsScreen/Layout/Actions/LobbyButton").pressed.emit()
	assert_eq(app.current_screen_id(), &"lobby")
	if app.current_screen_id() == &"lobby":
		lobby = host.get_child(0)
		assert_eq(lobby.get_node("Layout/Body/Settings/VictoryTarget").value, 5.0)
		assert_eq(_bot_difficulties(app.presentation_state.private_state()), configured)
		var restored_picker := lobby.find_child("PlayerAvatar", true, false) as MenuButton
		assert_true(restored_picker != null and restored_picker.get_popup().is_item_checked(GameTypes.AVATAR_IDS.find(chosen_avatar)))
		lobby.get_node("Layout/Footer/StartButton").pressed.emit()
		_complete_practice_match(session)
		host.get_node("ResultsScreen/Layout/Actions/RematchButton").pressed.emit()
		assert_eq(app.current_screen_id(), &"match")
		var rematch: Dictionary = app.presentation_state.private_state()
		assert_eq(rematch.victory_target, 5)
		assert_eq(_bot_difficulties(rematch), configured)
		assert_eq(rematch.players[0].avatar_id, chosen_avatar)
		host.get_child(0).leave_requested.emit()
		host.get_child(0).get_node("Content/PracticeButton").pressed.emit()
		assert_eq(app.presentation_state.private_state().players[0].avatar_id, chosen_avatar)
	await _unmount(app)


func _complete_practice_match(session: Variant) -> void:
	var state: Variant = session.get("_controller").state
	state.match_complete = true
	state.phase = GameTypes.Phase.COMPLETE
	session._publish_authority([])


func _bot_difficulties(snapshot: Dictionary) -> Dictionary:
	var bots: Dictionary = {}
	for player: Dictionary in snapshot.players:
		if player.get("is_bot", false):
			bots[player.player_id] = player.bot_difficulty
	return bots


func test_tutorial_button_opens_lessons_and_leaving_resets_progress() -> void:
	var app = await _mount_app()
	var host: Control = app.get_node("SafeArea/ScreenHost")
	host.get_child(0).get_node("Content/TutorialButton").pressed.emit()
	assert_eq(app.current_screen_id(), &"match")
	if app.current_screen_id() == &"match":
		var match_screen := host.get_child(0)
		assert_eq(match_screen.get_node("TableLayer/TopSeat/Info/Name").text, "Mika")
		var content := match_screen.get_node("Tutorial/Margin/Content")
		assert_true(match_screen.get_node("Tutorial").visible)
		assert_eq(content.get_node("Title").text, "Welcome to Zeitklus")
		for title in ["Two halves make one card", "The context clock", "The four piles", "How a round is won",
			"How context hands score", "Find your controls", "Open Rules & Cards"]:
			content.get_node("Next").pressed.emit()
			assert_eq(content.get_node("Title").text, title)
		assert_false(content.get_node("Next").visible)
		content.get_node("Next").pressed.emit()
		assert_eq(content.get_node("Title").text, "Open Rules & Cards")
		match_screen.get_node("HelpButton").pressed.emit()
		var rules: Control = match_screen.get_node("RulesAndCardsModal")
		var tabs := rules.find_child("RulesTabs", true, false) as TabContainer
		assert_true(rules.visible)
		assert_eq(content.get_node("Title").text, "Open Rules & Cards")
		assert_eq(tabs.get_tab_title(tabs.current_tab), "Hand Shapes")
		assert_eq(tabs.get_tab_title(2), "Context Hands")
		assert_eq(tabs.get_tab_title(3), "Ability Cards")
		rules.close()
		assert_eq(content.get_node("Title").text, "Read your abilities")
		content.get_node("Next").pressed.emit()
		assert_eq(content.get_node("Title").text, "Play a field ability")
		assert_false(content.get_node("Next").visible)
		match_screen.leave_requested.emit()
		assert_eq(app.current_screen_id(), &"menu")
		host.get_child(0).get_node("Content/TutorialButton").pressed.emit()
		assert_eq(host.get_child(0).get_node("Tutorial/Margin/Content/Title").text, "Welcome to Zeitklus")
		host.get_child(0).leave_requested.emit()
	await _unmount(app)


func test_live_sabotage_projects_a_different_animation_for_each_audience() -> void:
	var app = await _mount_app()
	var session := FakeSession.new()
	app.bind_session(session)
	var model := _match_model()
	model["screen_id"] = "match"
	model["ability_catalog"] = AbilityCatalog.public_catalog({})
	var common := {"ability_id": "rank_scramble", "source_player_id": "p1", "target_player_id": "p2"}
	var public_event := {"kind": "sabotage_resolved", "payload": common}
	var face := {"effective_context": 0, "effective_rank": 4, "effective_suit": 0}
	var after := face.merged({"effective_rank": 8}, true)
	var changes := [{"before": {"first": face, "second": face},
		"after": {"first": after, "second": face}, "half_index": 0}]
	for local_id in ["p1", "p2", ""]:
		model["private_player_id"] = local_id
		app.show_screen(&"match", model)
		var screen: Control = app.get_node("SafeArea/ScreenHost").get_child(0)
		var effects: Control = screen.get_node("AbilityEffects")
		var events := [public_event]
		if local_id == "p1":
			events.append({"kind": "sabotage_resolved", "payload": common.merged({"success": true})})
		elif local_id == "p2":
			events.append({"kind": "sabotage_resolved", "payload": common.merged({"card_changes": changes})})
		var sequence: int = app.presentation_state.sequence() + 1
		session.events_applied.emit(events, sequence)
		session.snapshot_applied.emit(model, sequence)
		var title: Label = effects.get_node("EffectTitle")
		var detail: RichTextLabel = effects.get_node("EffectDetail")
		var cards: Array = effects.get("_cards")
		assert_eq(title.text, "Sabotage" if local_id.is_empty() else "Rank Scramble")
		assert_true(detail.get_parsed_text().contains("Mira → North"))
		assert_eq(cards.size(), 0 if local_id.is_empty() else 1)
		assert_eq(effects.get("_pending").size(), 0)
		var timeline: Tween = effects.get("_timeline")
		if timeline != null:
			timeline.pause()
			if not cards.is_empty():
				assert_eq(cards[0].face_down, local_id == "p1")
				if local_id == "p2":
					assert_true(cards[0].first_face_text().contains("4"))
					timeline.custom_step(1.4)
					assert_true(cards[0].first_face_text().contains("8"))
					timeline.custom_step(1.2)
					assert_true(title.visible, "The victim can inspect the resolved face after the motion")
					assert_true(cards[0].first_face_text().contains("8"))
			timeline.custom_step(3.0)
		assert_false(title.visible)
		session.snapshot_applied.emit(model, sequence + 1)
		assert_false(title.visible, "A snapshot must not replay the live animation")
	await _unmount(app)


func test_practice_public_field_uses_the_live_clock_animation() -> void:
	var app = await _mount_app()
	app.start_practice()
	var screen_host: Control = app.get_node("SafeArea/ScreenHost")
	assert_eq(app.current_screen_id(), &"lobby")
	if app.current_screen_id() != &"lobby":
		await _unmount(app)
		return
	screen_host.get_child(0).get_node("Layout/Footer/StartButton").pressed.emit()
	var practice: Variant = app.get("_session")
	var state: Variant = practice.get("_controller").state
	var host: Variant = state.players[&"host"]
	var field: Variant
	for copy in state.ability_deck.get("_all_cards").values():
		if copy.definition.id == &"reverse_cycle":
			field = copy
			break
	assert_true(field != null)
	if field != null:
		state.ability_deck.get("_draw_cards").erase(field)
		for player in state.players.values():
			player.ability_hand.erase(field)
		field.move_to(AbilityState.Zone.HAND, &"host")
		host.ability_hand.append(field)
		var screen: Control = app.get_node("SafeArea/ScreenHost").get_child(0)
		var effects: Control = screen.get_node("AbilityEffects")
		practice.submit_command("field", {"command_id": "field", "kind": "play_public_ability",
			"payload": {"copy_id": str(field.copy_id), "choices": {}}})
		assert_eq(state.context_direction, -1)
		assert_eq(effects.get_node("EffectTitle").text, "Reverse Cycle")
		var clock: Control = screen.get_node("TableScenery/ContextClock")
		assert_eq(clock.get("_direction"), -1)
		var reversal: Tween = clock.get("_direction_tween")
		assert_true(reversal != null)
		if reversal != null:
			reversal.pause()
			reversal.custom_step(0.12)
			var reverse_art := clock.get_node("ReverseCycle") as TextureRect
			assert_true(reverse_art.self_modulate.a > 0.0 and reverse_art.self_modulate.a < 1.0)
		assert_eq(effects.get("_pending").size(), 0)
		assert_eq(effects.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	await _unmount(app)


func test_main_two_observer_sees_who_cast_the_nerf_without_private_card_animation() -> void:
	var app = await _mount_app()
	var model := _match_model()
	model["phase"] = GameTypes.Phase.MAIN_2
	model["private_player_id"] = "p2"
	model.players.append({"player_id": "p3", "name": "West", "seat_index": 2,
		"active": true, "connected": true, "spectator": false})
	app.show_screen(&"match", model)
	var screen: Control = app.get_node("SafeArea/ScreenHost").get_child(0)
	var effects: Control = screen.get_node("AbilityEffects")
	screen.present_ability_events([
		{"kind": "manipulation_resolved", "payload": {"ability_id": "mirror_rank",
			"source_player_id": "p1", "card_changes": []}},
		{"kind": "factor_modifier_applied", "payload": {"source_definition_id": "family_nerf",
			"source_player_id": "p1", "target_player_id": "p3", "category_id": "family",
			"numerator": -2, "denominator": 1}},
	])
	assert_eq(effects.get_node("EffectTitle").text, "Family Nerf")
	var detail := effects.get_node("EffectDetail") as RichTextLabel
	assert_true(detail.visible and detail.get_parsed_text().contains("Mira → West  ·  Family -2"))
	assert_eq(effects.get("_cards").size(), 0)
	assert_eq(effects.get("_pending").size(), 0)
	await _unmount(app)


func test_main_two_keeps_incoming_nerf_visible_and_identifies_a_queued_self_buff() -> void:
	var app = await _mount_app()
	var session := FakeSession.new()
	app.bind_session(session)
	var model := _match_model()
	model["phase"] = GameTypes.Phase.MAIN_2
	model["screen_id"] = "match"
	app.show_screen(&"match", model)
	var screen: Control = app.get_node("SafeArea/ScreenHost").get_child(0)
	var effects: Control = screen.get_node("AbilityEffects")
	var sequence: int = app.presentation_state.sequence() + 1
	session.events_applied.emit([
		{"kind": "factor_modifier_applied", "payload": {"source_definition_id": "family_nerf",
			"source_player_id": "p2", "target_player_id": "p1", "category_id": "family",
			"numerator": -1, "denominator": 2}},
		{"kind": "factor_modifier_applied", "payload": {"source_definition_id": "family_buff",
			"source_player_id": "p1", "target_player_id": "p1", "category_id": "family",
			"numerator": 1, "denominator": 2}},
	], sequence)
	session.snapshot_applied.emit(model, sequence)
	var title := effects.get_node("EffectTitle") as Label
	var detail := effects.get_node("EffectDetail") as RichTextLabel
	assert_eq(title.text, "Family Nerf")
	assert_true(detail.get_parsed_text().contains("North → You  ·  Family -0.5"))
	var timeline: Tween = effects.get("_timeline")
	assert_true(timeline != null)
	if timeline != null:
		timeline.pause()
		timeline.custom_step(1.8)
		assert_true(title.visible and title.text == "Family Nerf" and title.modulate.a > 0.7)
		timeline.custom_step(1.0)
		assert_eq(title.text, "Family Buff")
		assert_true(detail.get_parsed_text().contains("You → yourself  ·  Family +0.5"))
	assert_eq(effects.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	await _unmount(app)


func test_lobby_start_does_not_auto_ready_host_in_main_one() -> void:
	var app = await _mount_app()
	if app == null:
		return
	var session := FakeSession.new()
	app.bind_session(session)
	app.show_screen(&"lobby", _lobby_model())
	var lobby = app.get_node("SafeArea/ScreenHost").get_child(0)
	lobby.get_node("Layout/Footer/StartButton").pressed.emit()

	assert_eq(session.start_calls, 1)
	assert_eq(session.submissions, [])
	await _unmount(app)


func test_winning_end_stays_on_match_until_discards_complete() -> void:
	var app = await _mount_app()
	if app == null:
		return
	app.show_screen(&"match", _match_model())
	var end_state := _match_model()
	end_state["screen_id"] = "match"
	end_state["phase"] = GameTypes.Phase.END
	end_state["match_complete"] = true
	end_state["winner_id"] = "p1"
	end_state["required_ability_discards"] = 2
	app.present_state(end_state)
	assert_eq(app.current_screen_id(), &"match")

	end_state["phase"] = GameTypes.Phase.COMPLETE
	app.present_state(end_state)
	assert_eq(app.current_screen_id(), &"results")
	await _unmount(app)


func test_results_return_to_lobby_preserves_room_and_unlocks_settings() -> void:
	var app = await _mount_app()
	if app == null:
		return
	var complete := _match_model()
	complete["match_complete"] = true
	complete["winner_id"] = "p1"
	complete["end_reason"] = "victory_target"
	complete["room_code"] = "ABC234"
	complete["is_host"] = true
	app.show_screen(&"results", complete)
	var results = app.get_node("SafeArea/ScreenHost").get_child(0)
	results.get_node("Layout/Actions/LobbyButton").pressed.emit()
	assert_eq(app.current_screen_id(), &"lobby")
	var lobby = app.get_node("SafeArea/ScreenHost").get_child(0)
	assert_eq(lobby.get_node("Layout/Header/RoomCode").text, "ROOM  ABC234")
	assert_true(lobby.get_node("Layout/Body/Settings/VictoryTarget").editable)
	await _unmount(app)


func test_authoritative_screen_id_routes_lobby_then_match_without_mock_calls() -> void:
	var app = await _mount_app()
	if app == null:
		return
	var lobby := _lobby_model()
	lobby["screen_id"] = "lobby"
	app.present_state(lobby)
	assert_eq(app.current_screen_id(), &"lobby")

	var match_model := _match_model()
	match_model["screen_id"] = "match"
	app.present_state(match_model)
	assert_eq(app.current_screen_id(), &"match")
	assert_eq(
		app.get_node("SafeArea/ScreenHost").get_child(0).get_node("RoundBadge/Phase").text,
		"ROUND 1"
	)
	await _unmount(app)


func test_connection_banner_uses_player_friendly_failure_text() -> void:
	var app = await _mount_app()
	if app == null:
		return
	var session := FakeSession.new()
	app.bind_session(session)
	session.session_failed.emit("direct_connection_failed")
	var banner: PanelContainer = app.get_node("SafeArea/ConnectionBanner")
	var label: Label = app.get_node("SafeArea/ConnectionBanner/Label")
	assert_true(banner.visible)
	assert_true(label.text.contains("direct and relay"))
	assert_false(label.text.contains("direct_connection_failed"))
	session.session_failed.emit("relay_unavailable")
	assert_true(label.text.contains("relay fallback was unavailable"))
	await _unmount(app)


func test_create_and_join_errors_offer_a_copyable_connection_report() -> void:
	var app = await _mount_app()
	for page: StringName in [&"create_lobby", &"join_lobby"]:
		app.show_screen(page)
		var session := FakeSession.new()
		app.bind_session(session)
		var screen := app.get_node("SafeArea/ScreenHost").get_child(0) as MainMenuScreen
		var copy := screen.get_node_or_null("Content/CopyConnectionReport") as Button
		assert_true(copy != null, "Room forms should have a copy report button")
		if copy == null:
			continue
		assert_false(copy.visible)
		NetworkDiagnostics.log_event("host", "signaling_websocket_timeout")
		session.session_failed.emit("signaling_timeout")
		assert_true(copy.is_visible_in_tree())
		assert_true(str(screen.get("_connection_report")).contains("signaling_websocket_timeout"))
		screen.set_busy(true, "Trying again…")
		assert_false(copy.visible)
		assert_eq(screen.get("_connection_report"), "")
	await _unmount(app)


func test_failed_reconnect_keeps_the_failure_visible_in_the_match() -> void:
	var app = await _mount_app()
	if app == null:
		return
	var session := FakeSession.new()
	app.bind_session(session)
	var model := _match_model()
	model["screen_id"] = "match"
	app.present_state(model)
	var screen = app.get_node("SafeArea/ScreenHost").get_child(0)
	var message: Label = screen.get_node("ConnectionOverlay/Panel/Layout/Message")
	var action: Button = screen.get_node("ConnectionOverlay/Panel/Layout/ActionButton")
	session.session_failed.emit("host_lost")
	session.retry_result = ERR_CANT_CONNECT
	action.pressed.emit()
	assert_eq(app.current_screen_id(), &"match")
	assert_eq(app.connection_state().reason, "signaling_connect_failed")
	assert_eq(action.text, "TRY AGAIN")
	session.retry_result = ERR_DOES_NOT_EXIST
	action.pressed.emit()
	assert_eq(app.current_screen_id(), &"match")
	assert_eq(app.connection_state().reason, "reconnect_unavailable")
	assert_true(message.text.contains("seat"))
	assert_eq(action.text, "RETURN TO MENU")
	await _unmount(app)


func test_app_routes_stage_ack_back_to_match_and_sends_followup_lock() -> void:
	var app = await _mount_app()
	if app == null:
		return
	var session := FakeSession.new()
	app.bind_session(session)
	var model := _match_model()
	model["screen_id"] = "match"
	model["phase"] = 3
	model["private_hand"] = [{
		"card_id": "c1",
		"first": {"effective_context": 0, "effective_rank": 7, "effective_suit": 0, "kind": 0},
		"second": {"effective_context": 1, "effective_rank": 4, "effective_suit": 2, "kind": 0},
	}]
	app.present_state(model)
	var controls = app.get_node("SafeArea/ScreenHost").get_child(0).get_node("PhaseControls")
	for edit in range(3):
		controls.click_card(&"c1")
	assert_eq(session.submissions.map(func(item): return item.command.kind), [
		"update_hand_draft", "update_hand_draft", "update_hand_draft",
	])
	controls.get_node("HandPlayControls/ActionRow/SubmitButton").pressed.emit()
	assert_eq(session.submissions.size(), 4)
	assert_eq(session.submissions[-1].command.kind, "stage_hand")
	session.command_result_received.emit(session.submissions[-1].message_id, {
		"accepted": true, "error_code": "",
	})
	assert_eq(session.submissions.size(), 5)
	assert_eq(session.submissions[-1].command.kind, "lock_hand")
	await _unmount(app)


func test_startup_smoke_writes_marker_only_after_native_webrtc_initializes() -> void:
	var app = load(APP_PATH).instantiate()
	var marker_path := "user://startup-smoke-test.txt"
	if FileAccess.file_exists(marker_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(marker_path))
	var result: int = app.write_startup_smoke_marker(marker_path)
	assert_eq(result, OK)
	assert_true(FileAccess.file_exists(marker_path))
	var marker := FileAccess.get_file_as_string(marker_path)
	assert_true(marker.contains("startup_ok"))
	assert_true(marker.contains("webrtc_ok"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(marker_path))
	app.free()


func _lobby_model() -> Dictionary:
	return {
		"is_host": true, "room_code": "ABC234", "match_started": false,
		"active_player_count": 2, "spectator_count": 0, "lobby_unready_guests": 0,
		"players": [{"name": "Mira", "role": "active", "ready": true}, {"name": "North", "role": "active", "ready": true}],
		"settings": {
			"victory_mode": 0, "victory_target": 20, "information_visibility": 0,
			"start_timer_msec": 5000, "main_timer_msec": 10000,
			"hand_timer_msec": 30000, "end_timer_msec": 5000,
			"reconnect_grace_msec": 30000,
		},
		"connection": {"status": "connected", "reason": ""},
	}


func _match_model() -> Dictionary:
	return {
		"phase": 2, "round_number": 1, "active_context": 0, "context_direction": 1,
		"phase_deadline_msec": 10000, "now_msec": 0, "reaction_deadline_msec": -1,
		"private_player_id": "p1", "private_hand": [], "private_abilities": [],
		"private_staging": {"pending_manipulation": {}, "staged_submission": [], "hand_locked": false},
		"players": [
			{"player_id": "p1", "name": "Mira", "seat_index": 0, "spectator": false, "active": true, "connected": true, "ready": false, "hand_count": 0, "match_score": 21, "round_wins": 2},
			{"player_id": "p2", "name": "North", "seat_index": 1, "spectator": false, "active": true, "connected": true, "ready": false, "hand_count": 6, "match_score": 15, "round_wins": 1},
		],
		"active_fields": [], "frozen": false, "victory_mode": 0, "victory_target": 20,
		"pile_counts": {"0": {"draw_count": 70}, "1": {"draw_count": 70}, "2": {"draw_count": 70}},
	}


func _mount_app() -> Variant:
	if not ResourceLoader.exists(APP_PATH):
		assert_true(false, "%s must exist" % APP_PATH)
		return null
	var node = load(APP_PATH).instantiate()
	Engine.get_main_loop().root.add_child(node)
	await Engine.get_main_loop().process_frame
	return node


func _unmount(node: Node) -> void:
	node.queue_free()
	await Engine.get_main_loop().process_frame
