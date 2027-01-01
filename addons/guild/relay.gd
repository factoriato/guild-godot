class_name GuildRelay
extends RefCounted

## A UDP connection to the Co-op relay (TECH_SPEC §11). Call poll() every
## frame (the Guild autoload does it for relays from Guild.squire.coop).

const MAGIC := 0x4752
const BROADCAST := 0xFF
const NO_SLOT := 0xFE
const MAX_PAYLOAD := 1200
enum { T_BIND = 1, T_BOUND, T_DATA, T_PING, T_PONG, T_JOINED, T_LEFT, T_HOST, T_LEAVE, T_ERROR }

signal connected
signal data_received(from_slot: int, data: PackedByteArray)
signal peer_joined(slot: int)
signal peer_left(slot: int)
signal host_changed(slot: int)
signal relay_error(code: String)

var slot := -1
var host_slot := -1
var peers := {}
var rtt_ms := 0.0
var _udp := PacketPeerUDP.new()
var _seq := 0
var _closed := false


func connect_to(host: String, port: int, token: String) -> void:
	_udp.connect_to_host(host, port)
	_send(T_BIND, BROADCAST, token.to_utf8_buffer())


func is_bound() -> bool:
	return slot >= 0


func is_host() -> bool:
	return slot >= 0 and slot == host_slot


## Sends a payload (≤ 1,200 bytes) to one slot, or to everyone else with BROADCAST.
func send(to_slot: int, payload: PackedByteArray) -> void:
	if payload.size() > MAX_PAYLOAD:
		push_error("Guild relay: payloads are limited to 1,200 bytes.")
		return
	_send(T_DATA, to_slot, payload)


func ping() -> void:
	var b := PackedByteArray()
	b.resize(8)
	b.encode_s64(0, Time.get_ticks_usec())
	_send(T_PING, BROADCAST, b)


static func encode(type: int, from: int, to: int, seq: int, body: PackedByteArray) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(12)
	b.encode_u16(0, MAGIC)
	b[2] = 1
	b[3] = type
	b[4] = from
	b[5] = to
	b.encode_u16(6, 0)
	b.encode_u32(8, seq)
	b.append_array(body)
	return b


func _send(type: int, to: int, body: PackedByteArray) -> void:
	if _closed:
		return
	_seq += 1
	_udp.put_packet(encode(type, slot if slot >= 0 else NO_SLOT, to, _seq, body))


func poll() -> void:
	while _udp.get_available_packet_count() > 0:
		var p := _udp.get_packet()
		if p.size() < 12 or p.decode_u16(0) != MAGIC:
			continue
		var type := p[3]
		var from := p[4]
		var body := p.slice(12)
		match type:
			T_BOUND:
				slot = body[0]
				host_slot = body[1]
				for i in body[2]:
					if body[3 + i] != slot:
						peers[body[3 + i]] = true
				connected.emit()
			T_DATA:
				data_received.emit(from, body)
			T_PING:
				_send(T_PONG, BROADCAST, body)
			T_PONG:
				if body.size() >= 8:
					rtt_ms = (Time.get_ticks_usec() - body.decode_s64(0)) / 1000.0
			T_JOINED:
				peers[body[0]] = true
				peer_joined.emit(body[0])
			T_LEFT:
				peers.erase(body[0])
				peer_left.emit(body[0])
			T_HOST:
				host_slot = body[0]
				host_changed.emit(host_slot)
			T_ERROR:
				relay_error.emit(body.get_string_from_utf8())


func close() -> void:
	if _closed:
		return
	_send(T_LEAVE, BROADCAST, PackedByteArray())
	_closed = true
	_udp.close()
