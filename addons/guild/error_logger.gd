extends Logger

## Forwards script and engine errors to Lantern (deferred to the main thread).

var guild: Node
var _busy := false


func _init(g: Node) -> void:
	guild = g


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array) -> void:
	if _busy or error_type == ERROR_TYPE_WARNING:
		return
	_busy = true
	var kind := "ScriptError" if error_type == ERROR_TYPE_SCRIPT else "EngineError"
	var msg := rationale if rationale != "" else code
	guild.call_deferred("_report_error", kind, msg, function, file, line)
	_busy = false


func _log_message(_message: String, _error: bool) -> void:
	pass
