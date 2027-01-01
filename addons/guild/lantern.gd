extends RefCounted

## Lantern analytics: an offline queue with batching, gzip, retry with
## backoff, size limits matching the server, consent, and automatic session
## and install events.

# Limits from contracts/testvectors/limits.json.
const MAX_EVENT_BYTES := 8 * 1024
const MAX_PROPERTIES := 50
const MAX_PROPERTY_BYTES := 1024
const BATCH_SIZE := 100
const QUEUE_CAP := 5000
const QUEUE_MAX_BYTES := 2 * 1024 * 1024
const CORE := ["install", "session_start", "session_end", "purchase", "crash", "error", "experiment_exposure"]
const QUEUE_FILE := "user://guild/%s-queue.json"

var guild: Node
var session_id := ""
var consent := true
var _queue: Array[String] = []
var _queue_bytes := 0
var _dirty := false
var _last_save := 0.0
var _failures := 0
var _next_attempt := 0.0
var _flushing := false
var _session_start := 0.0
var _name_re := RegEx.create_from_string("^[a-z][a-z0-9_]{0,63}$")


func _init(g: Node) -> void:
	guild = g
	var saved = g.store_get("consent")
	consent = (saved == "1") if saved != null else not g.require_consent
	var f := FileAccess.open(QUEUE_FILE % g.environment, FileAccess.READ)
	if f:
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Array:
			for e in parsed:
				_queue.append(str(e))
				_queue_bytes += str(e).length()


func pending() -> int:
	return _queue.size()


## Turns analytics on or off (persisted). Off drops queued events.
func set_consent(granted: bool) -> void:
	consent = granted
	guild.store_set("consent", "1" if granted else "0")
	if not granted:
		_queue.clear()
		_queue_bytes = 0
		_dirty = true
		save_queue()


## Queues an event. Returns false when it's refused (limits, consent).
func track(name: String, properties := {}, _experiment := {}) -> bool:
	if not consent:
		return false
	if _name_re.search(name) == null:
		guild.log_message("Lantern: '%s' isn't a valid event name." % name)
		return false
	if properties.size() > MAX_PROPERTIES:
		guild.log_message("Lantern: events can have up to 50 properties.")
		return false
	for k in properties:
		if _name_re.search(str(k)) == null:
			guild.log_message("Lantern: property '%s' isn't a valid name." % k)
			return false
		var v = properties[k]
		var size: int = (v as String).to_utf8_buffer().size() if v is String else JSON.stringify(v).to_utf8_buffer().size()
		if size > MAX_PROPERTY_BYTES:
			guild.log_message("Lantern: property '%s' is over 1 KB." % k)
			return false
	var ev := {
		"event_id": _uuid7(), "name": name, "ts": _now_iso(), "session_id": session_id,
		"app_version": guild.app_version, "platform": guild.platform, "sdk": "godot/" + guild.VERSION,
	}
	if not properties.is_empty():
		ev["properties"] = properties
	if not _experiment.is_empty():
		ev["experiment_id"] = _experiment["id"]
		ev["variant"] = _experiment["variant"]
	var json := JSON.stringify(ev)
	if json.to_utf8_buffer().size() > MAX_EVENT_BYTES:
		guild.log_message("Lantern: '%s' is over 8 KB and was dropped." % name)
		return false
	_queue.append(json)
	_queue_bytes += json.length()
	_trim()
	_dirty = true
	if Time.get_unix_time_from_system() - _last_save >= 2.0:
		save_queue()
	return true


# Keeps the queue under 5,000 events and 2 MB: oldest custom events first.
func _trim() -> void:
	var from := 0
	while _queue.size() > QUEUE_CAP or _queue_bytes > QUEUE_MAX_BYTES:
		var idx := -1
		for i in range(from, _queue.size()):
			if not _is_core(_queue[i]):
				idx = i
				break
		if idx < 0:
			idx = 0
		else:
			from = idx
		_queue_bytes -= _queue[idx].length()
		_queue.remove_at(idx)


func _is_core(json: String) -> bool:
	for n in CORE:
		if json.contains("\"name\":\"%s\"" % n):
			return true
	return false


## Writes the queue to disk now (called on pause and quit).
func save_queue() -> void:
	if not _dirty:
		return
	var f := FileAccess.open(QUEUE_FILE % guild.environment, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_queue))
	_last_save = Time.get_unix_time_from_system()
	_dirty = false


## Sends queued events in batches of 100; failures back off from 1 s to 5 minutes.
func flush() -> GuildResult:
	if _flushing or not guild.squire.auth.is_signed_in() or Time.get_unix_time_from_system() < _next_attempt:
		return GuildResult.success(0)
	_flushing = true
	var sent := 0
	while not _queue.is_empty():
		var batch := _queue.slice(0, BATCH_SIZE)
		var body := ("{\"events\":[" + ",".join(batch) + "]}").to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_POST, "/lantern/v1/events", null, true, {"Content-Encoding": "gzip"}, body)
		if not r.ok and (r.status == 0 or r.status >= 500 or r.status in [401, 408, 429]):
			_failures += 1
			var delay := minf(300.0, pow(2.0, _failures - 1)) * randf_range(0.8, 1.2)
			_next_attempt = Time.get_unix_time_from_system() + delay
			guild.log_message("Lantern: send failed (%s); retrying in %d s." % [r.code, int(delay)])
			_flushing = false
			return r
		if not r.ok:
			guild.log_message("Lantern: batch refused (%s); dropped." % r.code)
		_failures = 0
		for i in batch.size():
			_queue_bytes -= _queue[0].length()
			_queue.remove_at(0)
		sent += batch.size()
		_dirty = true
		save_queue()
	_flushing = false
	return GuildResult.success(sent)


## Starts a session (and sends install on the first run).
func start_session() -> void:
	if guild.store_get("installed") == null and track("install"):
		guild.store_set("installed", "1")
	session_id = _uuid7().replace("-", "")
	_session_start = Time.get_unix_time_from_system()
	track("session_start")


## Ends the session with its duration.
func end_session() -> void:
	if session_id == "":
		return
	track("session_end", {"duration_seconds": roundi(Time.get_unix_time_from_system() - _session_start)})
	session_id = ""
	save_queue()


## Reports a crash or error (≤ 1 MB, no identifiers). frames: [{function, file, line}]
func report_crash(exception_type: String, message: String, frames: Array = [], fatal := true) -> void:
	if not consent or not guild.squire.auth.is_signed_in():
		return
	var body := {
		"report_id": _uuid7(), "ts": _now_iso(), "kind": "crash" if fatal else "error",
		"exception_type": exception_type, "message": message, "frames": frames,
		"session_id": session_id, "app_version": guild.app_version, "platform": guild.platform,
	}
	await guild.http.request(HTTPClient.METHOD_POST, "/lantern/v1/crashes", body, true)


static func _now_iso() -> String:
	var t := Time.get_unix_time_from_system()
	return Time.get_datetime_string_from_unix_time(int(t), false) + ".%03dZ" % int(fmod(t, 1.0) * 1000)


## UUIDv7: time-ordered event IDs.
static func _uuid7() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	var ms := int(Time.get_unix_time_from_system() * 1000.0)
	for i in 6:
		b[i] = (ms >> (40 - 8 * i)) & 0xFF
	b[6] = (b[6] & 0x0F) | 0x70
	b[8] = (b[8] & 0x3F) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20)]
