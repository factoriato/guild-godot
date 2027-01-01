extends RefCounted

## Crossroads: variants assigned locally from the experiments delivered with
## Remote Config, with the same function as the server, and one exposure
## event per experiment per session.

var guild: Node
var _exposed := {}
var _exposed_session := ""


func _init(g: Node) -> void:
	guild = g


## The player's variant of an experiment (by key), or "" when not in it.
func get_variant(experiment_key: String) -> String:
	var e := _find("key", experiment_key)
	return "" if e.is_empty() else _resolve(e)[0]


## The value of a Remote Config key, taking running experiments into account.
func get_config(config_key: String, default: Variant = null) -> Variant:
	var e := _find("config_key", config_key)
	if not e.is_empty():
		var r := _resolve(e)
		if r[0] != "" and r[1] != null:
			return int(r[1]) if (default is int and r[1] is float) else r[1]
	return guild.squire.remote_config.get_value(config_key, default)


func _find(field: String, value: String) -> Dictionary:
	for e in guild.squire.remote_config.experiments:
		if e is Dictionary and str(e.get(field, "")) == value:
			return e
	return {}


# Returns [variant, value]; value is null for the control (live value).
func _resolve(e: Dictionary) -> Array:
	var p: Dictionary = guild.squire.auth.player
	if p.is_empty() or not _in_audience(e, p):
		return ["", null]
	var variants := []
	var values := {}
	var controls := {}
	for v in e["variants"]:
		variants.append([str(v["id"]), int(v["weight"])])
		values[str(v["id"])] = v.get("value")
		if v.get("control", false):
			controls[str(v["id"])] = true
	var assigned := GuildAssign.assign(str(e["salt"]), str(p["id"]), float(e["allocation_pct"]), variants)
	var reported := assigned
	if reported == "" and str(e.get("kind", "experiment")) == "rollout":
		reported = "control" # rollout holdout (TECH_SPEC §7.3)
	if reported != "":
		_expose(str(e["id"]), reported)
	if assigned == "" or controls.has(assigned):
		return [assigned, null]
	return [assigned, values[assigned]]


func _in_audience(e: Dictionary, p: Dictionary) -> bool:
	var a: Dictionary = e.get("audience", {})
	var platforms: Array = a.get("platforms", [])
	if not platforms.is_empty():
		var ok := false
		for x in platforms:
			ok = ok or str(x).to_lower() == guild.platform.to_lower()
		if not ok:
			return false
	if str(a.get("min_version", "")) != "" and GuildAssign.compare_versions(guild.app_version, str(a["min_version"])) < 0:
		return false
	if str(a.get("max_version", "")) != "" and GuildAssign.compare_versions(guild.app_version, str(a["max_version"])) > 0:
		return false
	var days := int(a.get("new_players_days", 0))
	if days > 0:
		var created := Time.get_unix_time_from_datetime_string(str(p.get("created_at", "")).substr(0, 19))
		if created <= 0 or Time.get_unix_time_from_system() - created > days * 86400:
			return false
	return true


func _expose(experiment_id: String, variant: String) -> void:
	var s: String = guild.lantern.session_id
	if s != _exposed_session:
		_exposed.clear()
		_exposed_session = s
	if _exposed.has(experiment_id):
		return
	_exposed[experiment_id] = true
	guild.lantern.track("experiment_exposure", {}, {"id": experiment_id, "variant": variant})
