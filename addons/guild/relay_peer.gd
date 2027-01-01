class_name GuildRelayPeer
extends MultiplayerPeerExtension

## Godot high-level multiplayer over the Guild Co-op relay. The lobby host is
## the server (peer ID 1); members are slot + 2. Reliable transfers use
## GuildReliable. Set it as multiplayer.multiplayer_peer after the lobby starts:
##   var peer := GuildRelayPeer.new()
##   peer.start(Guild.squire.coop.connect_relay())
##   multiplayer.multiplayer_peer = peer

var relay: GuildRelay
var _channels := {} # slot → GuildReliable
var _inbox: Array = [] # [peer_id, data, mode]
var _target := 0
var _mode := TRANSFER_MODE_RELIABLE
var _channel := 0
var _status := CONNECTION_DISCONNECTED
var _last: Array = [0, PackedByteArray(), TRANSFER_MODE_RELIABLE]


func start(r: GuildRelay) -> void:
	relay = r
	_status = CONNECTION_CONNECTING
	relay.connected.connect(func():
		_status = CONNECTION_CONNECTED
		for s in relay.peers:
			peer_connected.emit(_id_of(s)))
	relay.peer_joined.connect(func(s): peer_connected.emit(_id_of(s)))
	relay.peer_left.connect(func(s):
		_channels.erase(s)
		peer_disconnected.emit(_id_of(s)))
	relay.host_changed.connect(func(_h): push_warning("Guild relay: the host changed; rebuild the multiplayer peer for the new host."))
	relay.data_received.connect(func(from, frame): _chan(from).receive(frame))


func _id_of(s: int) -> int:
	return 1 if s == relay.host_slot else s + 2


func _slot_of(id: int) -> int:
	return relay.host_slot if id == 1 else id - 2


func _chan(s: int) -> GuildReliable:
	if not _channels.has(s):
		var id := _id_of(s)
		_channels[s] = GuildReliable.new(func(f): relay.send(s, f), func(m): _inbox.append([id, m, TRANSFER_MODE_RELIABLE]))
	return _channels[s]


func _get_available_packet_count() -> int:
	return _inbox.size()


func _get_packet_script() -> PackedByteArray:
	_last = _inbox.pop_front()
	return _last[1]


func _put_packet_script(buffer: PackedByteArray) -> Error:
	if relay == null or not relay.is_bound():
		return ERR_UNCONFIGURED
	var reliable := _mode == TRANSFER_MODE_RELIABLE or buffer.size() > GuildRelay.MAX_PAYLOAD - 1
	var now := Time.get_ticks_msec()
	if _target == 0:
		for s in relay.peers:
			_chan(s).send(buffer, reliable, now)
	elif _target < 0:
		for s in relay.peers:
			if _id_of(s) != -_target:
				_chan(s).send(buffer, reliable, now)
	else:
		_chan(_slot_of(_target)).send(buffer, reliable, now)
	return OK


func _get_packet_peer() -> int:
	return _last[0]


func _get_packet_mode() -> TransferMode:
	return _last[2]


func _get_packet_channel() -> int:
	return 0


func _get_max_packet_size() -> int:
	return 255 * GuildReliable.MAX_FRAGMENT


func _set_transfer_channel(c: int) -> void:
	_channel = c


func _get_transfer_channel() -> int:
	return _channel


func _set_transfer_mode(m: TransferMode) -> void:
	_mode = m


func _get_transfer_mode() -> TransferMode:
	return _mode


func _set_target_peer(p: int) -> void:
	_target = p


func _is_server() -> bool:
	return relay != null and relay.is_host()


func _is_server_relay_supported() -> bool:
	return false


func _get_unique_id() -> int:
	return 1 if _is_server() else (relay.slot + 2 if relay != null and relay.slot >= 0 else 0)


func _get_connection_status() -> ConnectionStatus:
	return _status


func _poll() -> void:
	if relay == null:
		return
	relay.poll()
	var now := Time.get_ticks_msec()
	for c in _channels.values():
		c.tick(now)


func _close() -> void:
	if relay != null:
		relay.close()
	relay = null
	_status = CONNECTION_DISCONNECTED


func _disconnect_peer(p: int, _force: bool) -> void:
	_channels.erase(_slot_of(p))
