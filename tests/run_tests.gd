extends SceneTree

## Headless tests for the Guild Godot addon:
##   godot --headless --path sdk/godot --import
##   godot --headless --path sdk/godot --script res://tests/run_tests.gd
## With GUILD_E2E_ENDPOINT and GUILD_E2E_KEY set, also runs the end-to-end
## journey against a real server and prints {"player_id": …}.

var failures := 0
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func check(cond: bool, what: String) -> void:
	if cond:
		passed += 1
	else:
		failures += 1
		printerr("FAIL: ", what)


func _run() -> void:
	test_assignment_vectors()
	test_versions()
	test_reliable_channel()
	test_relay_encoding()
	await test_lantern_limits_and_queue()
	if OS.get_environment("GUILD_E2E_ENDPOINT") != "":
		await test_e2e()
	print("godot tests: %d passed, %d failed" % [passed, failures])
	quit(1 if failures > 0 else 0)


func test_assignment_vectors() -> void:
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://tests/testvectors/assignment.json"))
	check(doc["vectors"].size() >= 30, "vectors present")
	for v in doc["vectors"]:
		var b := GuildAssign.hash_buckets(v["salt"], v["player_id"])
		check(b[0] == int(v["alloc_bucket"]) and b[1] == int(v["variant_bucket"]), "buckets for %s" % v["player_id"])
		var variants := []
		for x in v["variants"]:
			variants.append([x["id"], int(x["weight"])])
		check(GuildAssign.assign(v["salt"], v["player_id"], float(v["allocation_pct"]), variants) == v["expected"], "assignment for %s/%s" % [v["salt"], v["player_id"]])


func test_versions() -> void:
	check(GuildAssign.compare_versions("1.5.0-beta", "1.4.0") == 1, "beta ≥ 1.4.0")
	check(GuildAssign.compare_versions("1.5.0-beta", "1.5.0") == -1, "beta < release")
	check(GuildAssign.compare_versions("1.10.0", "1.9.9") == 1, "numeric compare")


func test_reliable_channel() -> void:
	var in_flight := []
	var got := []
	var a: GuildReliable
	var b: GuildReliable
	a = GuildReliable.new(func(f): in_flight.append([true, f]), func(_m): pass)
	b = GuildReliable.new(func(f): in_flight.append([false, f]), func(m): got.append(m))
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var sent := []
	var now := 0
	for i in 40:
		var size := 3000 if i % 5 == 0 else 20
		var msg := PackedByteArray()
		for j in size:
			msg.append((i * 7 + j) & 0xFF)
		sent.append(msg)
		a.send(msg, true, now)
	for round in 300:
		if got.size() == sent.size():
			break
		var batch := in_flight.duplicate()
		in_flight.clear()
		batch.shuffle()
		for item in batch:
			if rng.randf() < 0.3:
				continue
			(b if item[0] else a).receive(item[1])
		now += 200
		a.tick(now)
		b.tick(now)
	check(got.size() == sent.size(), "all reliable messages delivered under 30%% loss (got %d of %d)" % [got.size(), sent.size()])
	var in_order := true
	for i in mini(got.size(), sent.size()):
		in_order = in_order and got[i] == sent[i]
	check(in_order, "reliable messages arrive in order and intact")


func test_relay_encoding() -> void:
	var p := GuildRelay.encode(3, 1, 0xFF, 7, PackedByteArray([9, 8]))
	check(p.size() == 14 and p.decode_u16(0) == 0x4752 and p[3] == 3 and p[4] == 1 and p[5] == 0xFF and p.decode_u32(8) == 7, "relay header")


func test_lantern_limits_and_queue() -> void:
	var g = root.get_node("Guild")
	var s := GuildSettings.new()
	s.endpoint = "http://127.0.0.1:9"
	s.development_public_key = "pk_dev_test"
	s.environment = "development"
	g.configure(s)
	var l = g.lantern
	l.set_consent(true)
	check(l.track("level_complete", {"level": 3}), "valid event queued")
	check(not l.track("Bad-Name"), "bad name refused")
	var many := {}
	for i in 51:
		many["p%d" % i] = i
	check(not l.track("x", many), "51 properties refused")
	check(not l.track("x", {"note": "a".repeat(1025)}), "1 KB+ property refused")
	check(l.track("x", {"note": "a".repeat(1024)}), "1 KB property accepted")
	var big := {}
	for i in 9:
		big["p%d" % i] = "y".repeat(1000)
	check(not l.track("big", big), "8 KB+ event refused")
	l.start_session()
	for i in 5050:
		l.track("spam")
	check(l.pending() == 5000, "queue capped at 5,000 (got %d)" % l.pending())
	var has_core := false
	for e in l._queue:
		has_core = has_core or e.contains("\"name\":\"session_start\"")
	check(has_core, "core events survive the cap")
	l.set_consent(false)
	check(l.pending() == 0, "consent off clears the queue")
	# Offline flush backs off instead of losing events.
	l.set_consent(true)
	l.track("level_complete")
	var r = await l.flush() # not signed in: no-op
	check(r.ok and l.pending() == 1, "flush without a player keeps events")


func test_e2e() -> void:
	var g = root.get_node("Guild")
	var s := GuildSettings.new()
	s.endpoint = OS.get_environment("GUILD_E2E_ENDPOINT")
	s.development_public_key = OS.get_environment("GUILD_E2E_KEY")
	s.environment = "e2e-%d" % Time.get_ticks_usec()
	g.configure(s)
	var r = await g.squire.auth.sign_in_anonymously()
	check(r.ok, "e2e sign in: %s" % r)
	if not r.ok:
		return
	g.lantern.start_session()
	r = await g.squire.storage.save("save.slot1", {"level": 3, "engine": "godot"})
	check(r.ok, "e2e save: %s" % r)
	r = await g.squire.storage.load("save.slot1")
	check(r.ok and r.value["value"]["engine"] == "godot", "e2e load: %s" % r)
	r = await g.squire.remote_config.refresh()
	check(r.ok, "e2e config: %s" % r)
	var key := OS.get_environment("GUILD_E2E_CONFIG_KEY")
	if key != "":
		check(g.squire.remote_config.has(key), "e2e config has %s" % key)
	var exp := OS.get_environment("GUILD_E2E_EXPERIMENT")
	var variant := ""
	if exp != "":
		variant = g.crossroads.get_variant(exp)
		check(variant != "", "e2e variant for %s" % exp)
	g.lantern.track("level_complete", {"level": 3})
	r = await g.lantern.flush()
	check(r.ok and g.lantern.pending() == 0, "e2e events sent: %s" % r)
	print(JSON.stringify({"player_id": g.squire.auth.player_id(), "variant": variant}))
