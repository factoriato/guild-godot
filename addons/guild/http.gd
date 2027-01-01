extends RefCounted

## HTTP for the Guild SDK: JSON in and out, the public key on every request,
## the player token where needed (refreshed 60 s before expiry, and once on
## token_expired).

var guild: Node
var _headers_cb: Callable


func _init(g: Node) -> void:
	guild = g


func request(method: int, path: String, body: Variant = null, player := false, extra := {}, raw: PackedByteArray = PackedByteArray()) -> GuildResult:
	for attempt in 2:
		var headers := PackedStringArray(["X-Guild-Key: " + guild.public_key, "Accept: application/json"])
		for k in extra:
			headers.append("%s: %s" % [k, extra[k]])
		if player:
			var tok: GuildResult = await guild.squire.auth._access_token()
			if not tok.ok:
				return tok
			headers.append("Authorization: Bearer " + str(tok.value))
		var data := raw
		if raw.is_empty() and body != null:
			data = JSON.stringify(body).to_utf8_buffer()
		if not data.is_empty():
			headers.append("Content-Type: application/json")
		var res := await _send(method, guild.endpoint.trim_suffix("/") + path, headers, data)
		if res[0] != OK:
			return GuildResult.failure(0, "network_error", "Couldn't reach Guild (%s)." % error_string(res[0]))
		var status: int = res[1]
		var text: String = (res[3] as PackedByteArray).get_string_from_utf8()
		var resp_headers: PackedStringArray = res[2]
		if status >= 200 and status < 300:
			var parsed: Variant = JSON.parse_string(text) if text != "" else null
			var out := GuildResult.success(parsed, status)
			out.set_meta("headers", resp_headers)
			return out
		if status == 304:
			return GuildResult.success(null, 304)
		var code := "http_%d" % status
		var msg := "Guild answered %d" % status
		var env: Variant = JSON.parse_string(text) if text != "" else null
		if env is Dictionary and env.has("error"):
			code = str(env["error"].get("code", code))
			msg = str(env["error"].get("message", msg))
		if player and attempt == 0 and status == 401 and code == "token_expired":
			var r: GuildResult = await guild.squire.auth._refresh()
			if not r.ok:
				return r
			continue
		return GuildResult.failure(status, code, msg)
	return GuildResult.failure(401, "unauthorized", "Sign the player in first.")


# Returns [error, status, headers, body].
func _send(method: int, url: String, headers: PackedStringArray, data: PackedByteArray) -> Array:
	var req := HTTPRequest.new()
	req.timeout = 30.0
	guild.add_child(req)
	var err := req.request_raw(url, headers, method, data)
	if err != OK:
		req.queue_free()
		return [err, 0, PackedStringArray(), PackedByteArray()]
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return [ERR_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray()]
	return [OK, res[1], res[2], res[3]]


static func header(headers: PackedStringArray, name: String) -> String:
	var prefix := name.to_lower() + ":"
	for h in headers:
		if h.to_lower().begins_with(prefix):
			return h.substr(prefix.length()).strip_edges()
	return ""
