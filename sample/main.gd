extends Control

## Exercises every Guild call. Set res://guild_settings.tres, then run. Run two
## instances and type the host's join code in the second to test 2-player co-op.

var relay: GuildRelay
@onready var out: RichTextLabel = $VBox/Log
@onready var code_edit: LineEdit = $VBox/Row/Code


func _ready() -> void:
	$VBox/Host.pressed.connect(_host)
	$VBox/Row/Join.pressed.connect(_join)
	Guild.started.connect(_on_started)


func _on_started(r: GuildResult) -> void:
	if not r.ok:
		_print("Startup failed: %s" % r.message)
		return
	_print("Signed in as %s" % Guild.squire.auth.player_id())
	await Guild.squire.profile.set_profile("Captain %d" % randi_range(1, 99))
	await Guild.squire.storage.save("save.slot1", {"level": 3, "coins": 120})
	var s: GuildResult = await Guild.squire.storage.load("save.slot1")
	_print("Loaded save.slot1: %s" % JSON.stringify(s.value))
	_print("cabin_chaos_level = %s (variant: %s)" % [Guild.crossroads.get_config("cabin_chaos_level", 3), Guild.crossroads.get_variant("cabin_chaos_v2")])
	Guild.lantern.track("level_complete", {"level": 3, "seconds": 42.5})
	await Guild.lantern.flush()
	_print("Sent analytics events")
	var lb: GuildResult = await Guild.squire.leaderboards.submit("distance", 1200)
	_print("Leaderboard: %s" % (JSON.stringify(lb.value) if lb.ok else lb.code))


func _host() -> void:
	var r: GuildResult = await Guild.squire.coop.create_lobby(2)
	if not r.ok:
		_print("Co-op: %s" % r.message)
		return
	_print("Lobby %s: share this code" % r.value["code"])
	await Guild.squire.coop.start()
	_connect_relay()


func _join() -> void:
	var r: GuildResult = await Guild.squire.coop.join_by_code(code_edit.text)
	if not r.ok:
		_print("Join: %s" % r.message)
		return
	if not Guild.squire.coop.current.has("relay"):
		await Guild.squire.coop.refresh()
	_connect_relay()


func _connect_relay() -> void:
	relay = Guild.squire.coop.connect_relay()
	relay.connected.connect(func():
		_print("Relay: slot %d, host %d" % [relay.slot, relay.host_slot])
		relay.send(GuildRelay.BROADCAST, ("hello from %d" % relay.slot).to_utf8_buffer()))
	relay.data_received.connect(func(from, data): _print("From slot %d: %s" % [from, data.get_string_from_utf8()]))
	relay.peer_joined.connect(func(p): relay.send(p, "welcome".to_utf8_buffer()))
	relay.host_changed.connect(func(h): _print("Host is now slot %d" % h))


func _print(s: String) -> void:
	print("[GuildSample] ", s)
	out.text = s + "\n" + out.text
