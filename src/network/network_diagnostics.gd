extends RefCounted

# Match stable protocol codes only. Signaling and peers can send arbitrary error text.
const PUBLIC_REASONS := [
	"active_capacity_reached", "backpressure", "connection_closed", "connection_lost",
	"direct_connection_failed", "heartbeat_timeout", "host_closed", "host_lost",
	"invalid_reconnect_token", "invalid_signaling_payload", "join_rejected",
	"not_active_player", "player_not_disconnected", "reconnect_grace_expired",
	"reconnect_send_failed", "reconnect_unavailable", "relay_unavailable", "room_closed",
	"room_not_found", "signaling_closed", "signaling_send_failed", "signaling_timeout",
	"spectator_capacity_reached", "transport_send_failed",
]
const REPORT_EVENT_LIMIT := 64
const REPORT_EVENTS := [
	"data_channel_open", "heartbeat_timeout", "peer_disconnected",
	"reconnect_accepted", "reconnect_data_channel_open", "reconnect_failed",
	"reconnect_not_configured", "reconnect_record_missing_or_expired", "reconnect_rejected",
	"reconnect_started", "session_failed", "signaling_join_pending", "signaling_ready",
	"signaling_reply_timeout", "signaling_websocket_open", "signaling_websocket_timeout",
	"transport_failed",
]
const RECONNECT_ERROR_PREFIX := "reconnect_socket_open_failed_"

static var _recent_events := PackedStringArray()


static func log_event(role: String, event: String, reason: String = "") -> void:
	var detail := ""
	if not reason.is_empty():
		var code := reason.trim_prefix("reconnect_rejected:")
		detail = " reason=" + (code if code in PUBLIC_REASONS else "other")
	var timestamp := Time.get_datetime_string_from_system(true)
	print("[network] %sZ %s %s%s" % [timestamp, role, event, detail])
	var report_role := role if role in ["host", "client"] else "unknown"
	var report_event := event if event in REPORT_EVENTS else "other_event"
	if event.begins_with(RECONNECT_ERROR_PREFIX):
		var suffix := event.trim_prefix(RECONNECT_ERROR_PREFIX)
		if suffix.is_valid_int():
			var error := int(suffix)
			if error > OK and error <= ERR_PRINTER_ON_FIRE:
				report_event = RECONNECT_ERROR_PREFIX + str(error)
	_recent_events.append("[network] %sZ %s %s%s" % [timestamp, report_role, report_event, detail])
	if _recent_events.size() > REPORT_EVENT_LIMIT:
		_recent_events.remove_at(0)


static func clear_recent_events() -> void:
	_recent_events.clear()


static func connection_report() -> String:
	var header := "Zeitklus connection report\n%s · Godot %s\n\n" % [
		OS.get_name(), Engine.get_version_info().get("string", ""),
	]
	return header + ("No connection events recorded." if _recent_events.is_empty() else "\n".join(_recent_events))
