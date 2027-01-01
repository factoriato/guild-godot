extends Node

## The Guild SDK for Godot (autoload "Guild"). Settings come from
## res://guild_settings.tres. Typical use:
##   await Guild.squire.auth.sign_in_anonymously()
##   await Guild.squire.storage.save("save.slot1", {"level": 3})
##   var chaos = Guild.squire.remote_config.get_value("cabin_chaos_level", 3)
##   Guild.lantern.track("level_complete", {"level": 3})

const VERSION := "0.1.0"
const SETTINGS_PATH := "res://guild_settings.tres"

const _Http := preload("res://addons/guild/http.gd")
const _Squire := preload("res://addons/guild/squire.gd")
const _Lantern := preload("res://addons/guild/lantern.gd")
const _Crossroads := preload("res://addons/guild/crossroads.gd")

## Emitted when startup sign-in and config refresh finish (result.ok tells if it worked).
signal started(result: GuildResult)

var endpoint := "http://localhost:8700"
var public_key := ""
var project_id := ""
var environment := "development"
var app_version := ""
var platform := ""
var require_consent := false

var http
var squire
var lantern
var crossroads
var _store := ConfigFile.new()
var _store_path := ""
var _flush_timer := 0.0
var _ready_flag := false


func _ready() -> void:
	var settings: GuildSettings = load(SETTINGS_PATH) if ResourceLoader.exists(SETTINGS_PATH) else null
	if settings != null and settings.public_key() != "":
		configure(settings)
		if settings.capture_errors:
			_capture_errors()
		if settings.auto_sign_in:
			_start()


## Sets up the client (called automatically when res://guild_settings.tres has a key).
func configure(settings: GuildSettings) -> void:
	endpoint = settings.endpoint
	public_key = settings.public_key()
	project_id = settings.project_id
	environment = settings.environment
	require_consent = settings.require_consent
	app_version = str(ProjectSettings.get_setting("application/config/version", ""))
	platform = OS.get_name()
	_store_path = "user://guild/%s.cfg" % environment
	DirAccess.make_dir_recursive_absolute("user://guild")
	_store = ConfigFile.new()
	_store.load(_store_path)
	http = _Http.new(self)
	squire = _Squire.new(self)
	lantern = _Lantern.new(self)
	crossroads = _Crossroads.new(self)
	_ready_flag = true


func is_ready() -> bool:
	return _ready_flag


func _start() -> void:
	var r: GuildResult = await squire.auth.sign_in_anonymously()
	if r.ok:
		lantern.start_session()
		var c: GuildResult = await squire.remote_config.refresh()
		if not c.ok:
			r = c
	if not r.ok:
		push_warning("Guild: startup: %s (the cached config is used until the server is reachable)" % r.message)
	started.emit(r)


func _process(delta: float) -> void:
	if not _ready_flag:
		return
	squire.coop._poll()
	_flush_timer += delta
	if _flush_timer >= 10.0:
		_flush_timer = 0.0
		lantern.flush()


func _notification(what: int) -> void:
	if not _ready_flag:
		return
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT:
			if OS.has_feature("mobile"):
				lantern.end_session()
				lantern.flush()
		NOTIFICATION_APPLICATION_RESUMED:
			lantern.start_session()
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_PREDELETE:
			lantern.end_session()
			lantern.save_queue()


# --- persistence (tokens, config cache, event queue) ---

func store_get(key: String, default: Variant = null) -> Variant:
	if not _store.has_section_key("guild", key):
		return default
	return _store.get_value("guild", key)


func store_set(key: String, value: Variant) -> void:
	_store.set_value("guild", key, value)
	_store.save(_store_path)


func store_delete(key: String) -> void:
	if _store.has_section_key("guild", key):
		_store.erase_section_key("guild", key)
		_store.save(_store_path)


func log_message(msg: String) -> void:
	print("[Guild] ", msg)


# Script errors become Lantern error reports (Godot 4.5+ Logger API).
func _capture_errors() -> void:
	if not ClassDB.class_exists("Logger"):
		return
	var logger = load("res://addons/guild/error_logger.gd").new(self)
	OS.add_logger(logger)


func _report_error(kind: String, message: String, function: String, file: String, line: int) -> void:
	lantern.report_crash(kind, message, [{"function": function, "file": file, "line": line}], false)
