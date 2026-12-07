extends "res://tests/test_case.gd"

const Diagnostics := preload("res://src/network/network_diagnostics.gd")


func test_connection_report_uses_only_public_diagnostic_fields() -> void:
	Diagnostics.clear_recent_events()
	assert_true(Diagnostics.connection_report().contains("No connection events recorded."))
	Diagnostics.log_event("host", "signaling_websocket_timeout", "signaling_timeout")
	Diagnostics.log_event("client", "reconnect_socket_open_failed_25")
	Diagnostics.log_event("Example Player", "ABC234-192.0.2.1", "private-reconnect-token")
	var report := Diagnostics.connection_report()
	assert_true(report.contains("host signaling_websocket_timeout reason=signaling_timeout"))
	assert_true(report.contains("client reconnect_socket_open_failed_25"))
	assert_true(report.contains("unknown other_event reason=other"))
	for private_value in ["Example Player", "ABC234", "192.0.2.1", "private-reconnect-token"]:
		assert_false(report.contains(private_value))
	Diagnostics.clear_recent_events()
	assert_false(Diagnostics.connection_report().contains("signaling_websocket_timeout"))
