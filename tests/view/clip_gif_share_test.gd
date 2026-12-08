extends "res://tests/test_case.gd"

const Library := preload("res://src/view/replay/replay_library.gd")
const SHARE_SCRIPT := "res://src/view/replay/clip_gif_share.gd"
const EXAMPLE_URL := "https://files.catbox.moe/abc123.gif"


func test_clip_share_link_persists_through_rename_and_restart() -> void:
	var directory := "user://replay-tests/" + Library.new_id()
	var library := Library.new(directory)
	var id := Library.new_id()
	var pending := FileAccess.open(library.clip_pending_path(id), FileAccess.WRITE)
	pending.store_buffer(PackedByteArray([1]))
	pending.close()
	assert_eq(library.complete_clip(id, "Merged clip"), OK)
	assert_false(library.entries("clip")[0].has("share_url"))
	if not library.has_method("save_clip_share_url"):
		assert_true(false, "Clip metadata must be able to store a share URL")
	else:
		assert_eq(library.call("save_clip_share_url", id, "https://other.example/abc123.gif"), ERR_INVALID_DATA)
		assert_eq(library.call("save_clip_share_url", id, EXAMPLE_URL), OK)
		assert_eq(library.rename_clip(id, "Highlights"), OK)
		assert_eq(library.favorite("clip", id, true), OK)
		var reopened := Library.new(directory).metadata("clip", id)
		assert_eq(reopened.get("share_url"), EXAMPLE_URL)
		assert_eq(reopened.title, "Highlights")
		assert_true(reopened.favorite)
	library.remove("clip", id)


func test_catbox_request_sends_only_the_gif_and_accepts_only_a_successful_share_url() -> void:
	assert_true(ResourceLoader.exists(SHARE_SCRIPT), "The clip library needs a Catbox upload job")
	if not ResourceLoader.exists(SHARE_SCRIPT):
		return
	var share = load(SHARE_SCRIPT)
	var gif := "GIF89a".to_ascii_buffer()
	var body: PackedByteArray = share._multipart_body(gif, "test-boundary")
	assert_eq(body.get_string_from_ascii(), (
		"--test-boundary\r\nContent-Disposition: form-data; name=\"reqtype\"\r\n\r\nfileupload\r\n"
		+ "--test-boundary\r\nContent-Disposition: form-data; name=\"fileToUpload\"; filename=\"zeitklus.gif\"\r\n"
		+ "Content-Type: image/gif\r\n\r\nGIF89a\r\n--test-boundary--\r\n"
	))
	var success := (EXAMPLE_URL + "\r\n").to_utf8_buffer()
	assert_eq(share._response_url(HTTPRequest.RESULT_SUCCESS, 200, success), EXAMPLE_URL)
	assert_eq(share._response_url(HTTPRequest.RESULT_SUCCESS, 413, success), "")
	assert_eq(share._response_url(HTTPRequest.RESULT_TIMEOUT, 200, success), "")
	assert_eq(share._response_url(HTTPRequest.RESULT_SUCCESS, 200,
		"https://files.catbox.moe.example/abc123.gif".to_utf8_buffer()), "")
	assert_eq(share._response_url(HTTPRequest.RESULT_SUCCESS, 200,
		(EXAMPLE_URL + "?redirect=1").to_utf8_buffer()), "")
