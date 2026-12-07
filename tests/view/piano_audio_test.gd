extends "res://tests/test_case.gd"

const PIANO_AUDIO_PATH := "res://src/view/match/piano_audio.gd"


func test_recorded_notes_loop_at_the_right_pitch_and_overlap_between_players() -> void:
	var script := load(PIANO_AUDIO_PATH) as GDScript if ResourceLoader.exists(PIANO_AUDIO_PATH) else null
	assert_true(script != null and script.can_instantiate(), "Piano audio is available")
	if script == null or not script.can_instantiate():
		return
	var tree := Engine.get_main_loop() as SceneTree
	var piano = script.new()
	tree.root.add_child(piano)
	piano.press(&"alice", 48)
	piano.press(&"bob", 72)
	piano.press(&"alice", 48)
	piano.press(&"invalid", 73)
	assert_eq(piano.get_child_count(), 2)
	var lowest := piano.get_child(0) as AudioStreamPlayer
	var highest := piano.get_child(1) as AudioStreamPlayer
	assert_true(lowest.stream.resource_path.ends_with("/c3.wav"))
	assert_true(highest.stream.resource_path.ends_with("/c5.wav"))
	assert_true(is_equal_approx(lowest.pitch_scale, 1.0))
	assert_true(is_equal_approx(highest.pitch_scale, 1.0))
	assert_eq(lowest.bus, &"Widgets")
	assert_eq((highest.stream as AudioStreamWAV).loop_mode, AudioStreamWAV.LOOP_FORWARD)
	assert_true((highest.stream as AudioStreamWAV).loop_begin > 0)

	piano.press(&"sharp", 49)
	var sharp := piano.get_child(2) as AudioStreamPlayer
	assert_eq(sharp.stream, lowest.stream)
	assert_true(is_equal_approx(sharp.pitch_scale, pow(2.0, 1.0 / 12.0)))
	piano.release(&"sharp", 49)

	piano.release(&"alice", 49)
	await tree.create_timer(0.35).timeout
	assert_eq(piano.get_child_count(), 2)
	var held_volume := lowest.volume_db
	piano.release(&"alice", 48)
	await tree.create_timer(0.24).timeout
	assert_true(is_instance_valid(lowest), "The released note is still fading after 240 ms")
	if is_instance_valid(lowest):
		assert_true(lowest.playing and lowest.volume_db < held_volume and lowest.volume_db > -60.0)
	await tree.create_timer(0.13).timeout
	assert_eq(piano.get_child_count(), 1)
	assert_true(highest.playing)
	piano.stop_all()
	await tree.create_timer(0.1).timeout
	assert_eq(piano.get_child_count(), 0)
	piano.queue_free()
