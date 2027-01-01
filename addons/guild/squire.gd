extends RefCounted

## Squire: player identity, data, Remote Config, Leaderboards and Co-op Sessions.

var auth: Auth
var profile: Profile
var storage: Storage
var remote_config: RemoteConfig
var leaderboards: Leaderboards
var coop: Coop


func _init(g: Node) -> void:
	auth = Auth.new(g)
	profile = Profile.new(g)
	storage = Storage.new(g)
	remote_config = RemoteConfig.new(g)
	leaderboards = Leaderboards.new(g)
	coop = Coop.new(g)


class Auth:
	extends RefCounted
	const REFRESH_KEY := "refresh_token"
	const PLAYER_KEY := "player"
	signal signed_in(player: Dictionary)
	var guild: Node
	## The signed-in player (id, display_name, created_at, anonymous, data), or {}.
	var player := {}
	var _access := ""
	var _expires := 0.0
	var _refreshing := false

	func _init(g: Node) -> void:
		guild = g

	func player_id() -> String:
		return str(player.get("id", ""))

	func is_signed_in() -> bool:
		return not player.is_empty()

	## Resumes the saved session if there is one, otherwise creates an anonymous player.
	func sign_in_anonymously() -> GuildResult:
		if is_signed_in():
			return GuildResult.success(player)
		if guild.store_get(REFRESH_KEY) != null:
			var r: GuildResult = await _refresh()
			if r.ok:
				return GuildResult.success(player)
			if r.status != 401 and r.status != 403:
				return r
			guild.store_delete(REFRESH_KEY)
		return _accept(await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/auth/anonymous", _client_info()))

	## Signs in the player bound to this device (created on first use).
	func sign_in_with_device(device_id: String = "") -> GuildResult:
		if device_id == "":
			device_id = OS.get_unique_id()
		var body := _client_info()
		body["device_id"] = device_id
		return _accept(await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/auth/device", body))

	func link_custom_id(custom_id: String) -> GuildResult:
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/auth/link", {"custom_id": custom_id}, true)
		if r.ok:
			player = r.value
		return r

	func sign_out() -> GuildResult:
		var rt = guild.store_get(REFRESH_KEY)
		if rt != null:
			await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/auth/signout", {"refresh_token": rt})
		guild.store_delete(REFRESH_KEY)
		guild.store_delete(PLAYER_KEY)
		player = {}
		_access = ""
		return GuildResult.success(null)

	func _client_info() -> Dictionary:
		return {"platform": guild.platform, "app_version": guild.app_version}

	func _accept(r: GuildResult) -> GuildResult:
		if not r.ok:
			return r
		var d: Dictionary = r.value
		_access = str(d["access_token"])
		_expires = Time.get_unix_time_from_system() + float(d["expires_in"])
		guild.store_set(REFRESH_KEY, str(d["refresh_token"]))
		player = d["player"]
		guild.store_set(PLAYER_KEY, JSON.stringify(player))
		signed_in.emit(player)
		return GuildResult.success(player)

	func _refresh() -> GuildResult:
		var rt = guild.store_get(REFRESH_KEY)
		if rt == null:
			return GuildResult.failure(401, "unauthorized", "Sign the player in first.")
		return _accept(await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/auth/refresh", {"refresh_token": rt}))

	## A valid access token, refreshed 60 s before expiry.
	func _access_token() -> GuildResult:
		if _access != "" and Time.get_unix_time_from_system() < _expires - 60.0:
			return GuildResult.success(_access)
		while _refreshing:
			await guild.get_tree().process_frame
		if _access != "" and Time.get_unix_time_from_system() < _expires - 60.0:
			return GuildResult.success(_access)
		_refreshing = true
		var r: GuildResult = await _refresh()
		_refreshing = false
		return GuildResult.success(_access) if r.ok else r


class Profile:
	extends RefCounted
	var guild: Node

	func _init(g: Node) -> void:
		guild = g

	func get_profile() -> GuildResult:
		return await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/players/me", null, true)

	## Updates display name, avatar and/or data (counts toward the 1 MB per player).
	func set_profile(display_name = null, avatar = null, data = null) -> GuildResult:
		var body := {}
		if display_name != null:
			body["display_name"] = display_name
		if avatar != null:
			body["avatar"] = avatar
		if data != null:
			body["data"] = data
		return await guild.http.request(HTTPClient.METHOD_PATCH, "/squire/v1/players/me", body, true)


class Storage:
	extends RefCounted
	const MAX_VALUE_BYTES := 256 * 1024
	var guild: Node
	var _key_re := RegEx.create_from_string("^[a-z0-9_.-]{1,128}$")

	func _init(g: Node) -> void:
		guild = g

	## Saves a value (≤ 256 KB). expected_version ≥ 0 makes it an optimistic write.
	func save(key: String, value: Variant, expected_version := -1) -> GuildResult:
		if _key_re.search(key) == null:
			return GuildResult.failure(400, "invalid_key", "Keys use a–z, 0–9, _ . - (up to 128 characters).")
		var body := JSON.stringify({"value": value}).to_utf8_buffer()
		if body.size() - 10 > MAX_VALUE_BYTES:
			return GuildResult.failure(413, "value_too_large", "A key can hold up to 256 KB.")
		var extra := {"If-Match": str(expected_version)} if expected_version >= 0 else {}
		return await guild.http.request(HTTPClient.METHOD_PUT, "/squire/v1/players/me/storage/" + key, null, true, extra, body)

	## Loads {key, value, version}; result.value is null when the key doesn't exist.
	func load(key: String) -> GuildResult:
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/players/me/storage/" + key, null, true)
		if not r.ok and r.status == 404:
			return GuildResult.success(null, 404)
		return r

	func delete(key: String) -> GuildResult:
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_DELETE, "/squire/v1/players/me/storage/" + key, null, true)
		return GuildResult.success(null) if (r.ok or r.status == 404) else r

	## Reads shared global data (read-only to game clients).
	func load_global(key: String) -> GuildResult:
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/global/" + key)
		if not r.ok and r.status == 404:
			return GuildResult.success(null, 404)
		return r


class RemoteConfig:
	extends RefCounted
	const CACHE_KEY := "config"
	signal updated
	var guild: Node
	var version := 0
	var values := {}
	var experiments := []
	var _etag := ""

	func _init(g: Node) -> void:
		guild = g
		var cached = g.store_get(CACHE_KEY)
		if cached is String:
			var d = JSON.parse_string(cached)
			if d is Dictionary:
				_apply(d)

	## The cached value for key, or default. Never waits.
	func get_value(key: String, default: Variant = null) -> Variant:
		if not values.has(key):
			return default
		var v = values[key]
		if default is int and v is float:
			return int(v)
		return v

	func has(key: String) -> bool:
		return values.has(key)

	## Fetches the live config (If-None-Match; 304 keeps the cache).
	func refresh() -> GuildResult:
		var extra := {"If-None-Match": _etag} if _etag != "" else {}
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/config", null, false, extra)
		if r.ok and r.value is Dictionary:
			_apply(r.value)
			_etag = guild.http.header(r.get_meta("headers", PackedStringArray()), "ETag")
			guild.store_set(CACHE_KEY, JSON.stringify(r.value))
			updated.emit()
		return r

	func _apply(d: Dictionary) -> void:
		values = d.get("values", {})
		version = int(d.get("version", 0))
		experiments = d.get("experiments", [])


class Leaderboards:
	extends RefCounted
	var guild: Node

	func _init(g: Node) -> void:
		guild = g

	## Submits a score; value = {score, rank, improved, period}.
	func submit(board: String, score: int, metadata = null) -> GuildResult:
		var body := {"score": score}
		if metadata != null:
			body["metadata"] = metadata
		return await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/leaderboards/%s/scores" % board, body, true)

	## value = {board, period, total, entries: [{rank, player_id, display_name, score}]}
	func get_top(board: String, limit := 10) -> GuildResult:
		return await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/leaderboards/%s/top?limit=%d" % [board, limit], null, true)

	func get_around(board: String, radius := 5) -> GuildResult:
		return await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/leaderboards/%s/around?radius=%d" % [board, radius], null, true)


class Coop:
	extends RefCounted
	var guild: Node
	## The current lobby (id, code, state, members, relay: {host, port, token, slot}), or {}.
	var current := {}
	var _relays: Array = []

	func _init(g: Node) -> void:
		guild = g

	func create_lobby(max_players := 4, metadata = null) -> GuildResult:
		var body := {"max_players": max_players}
		if metadata != null:
			body["metadata"] = metadata
		return _keep(await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/coop/lobbies", body, true))

	## Joins by 6-character code (letters and digits, no 0/O/1/I).
	func join_by_code(code: String) -> GuildResult:
		return _keep(await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/coop/join", {"code": code.strip_edges().to_upper()}, true))

	func refresh() -> GuildResult:
		return _keep(await guild.http.request(HTTPClient.METHOD_GET, "/squire/v1/coop/lobbies/" + str(current["id"]), null, true))

	## Host only: starts the session; members get relay allocations.
	func start() -> GuildResult:
		return _keep(await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/coop/lobbies/%s/start" % current["id"], null, true))

	func kick(player_id: String) -> GuildResult:
		return await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/coop/lobbies/%s/kick" % current["id"], {"player_id": player_id}, true)

	func leave() -> GuildResult:
		if current.is_empty():
			return GuildResult.success(null)
		var r: GuildResult = await guild.http.request(HTTPClient.METHOD_POST, "/squire/v1/coop/lobbies/%s/leave" % current["id"], null, true)
		current = {}
		return r

	## Connects to the current lobby's relay (polled every frame by the autoload).
	func connect_relay() -> GuildRelay:
		if not current.has("relay"):
			push_error("Guild: start the lobby (or refresh after the host starts) to get a relay allocation.")
			return null
		var r = current["relay"]
		var relay := GuildRelay.new()
		relay.connect_to(str(r["host"]), int(r["port"]), str(r["token"]))
		_relays.append(relay)
		return relay

	func disconnect_relay(relay: GuildRelay) -> void:
		_relays.erase(relay)
		relay.close()

	func _poll() -> void:
		for r in _relays:
			r.poll()

	func _keep(r: GuildResult) -> GuildResult:
		if r.ok and r.value is Dictionary:
			current = r.value
		return r
