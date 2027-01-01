class_name GuildResult
extends RefCounted

## The outcome of a Guild call: check ok, then read value; otherwise code and message
## carry the server's error (for example value_too_large).

var ok := false
var value: Variant = null
var status := 0
var code := ""
var message := ""


static func success(v: Variant, st := 200) -> GuildResult:
	var r := GuildResult.new()
	r.ok = true
	r.value = v
	r.status = st
	return r


static func failure(st: int, c: String, m: String) -> GuildResult:
	var r := GuildResult.new()
	r.status = st
	r.code = c
	r.message = m
	return r


func _to_string() -> String:
	return "GuildResult(ok)" if ok else "GuildResult(%d %s: %s)" % [status, code, message]
