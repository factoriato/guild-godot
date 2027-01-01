class_name GuildReliable
extends RefCounted

## Reliable, ordered, fragmented delivery over the relay (same frames as the
## Unity SDK's ReliableChannel):
##   0 | payload                               unreliable
##   1 | seq u16 | frag u8 | count u8 | data    reliable fragment
##   2 | seq u16                                ack

const MAX_FRAGMENT := 1100
var rto_ms := 150
var max_retries := 100
var failed := false
var _output: Callable
var _deliver: Callable
var _next_send := 0
var _next_deliver := 0
var _pending := {} # seq → [frame, sent_at_ms, tries]
var _received := {}
var _assembling := PackedByteArray()


func _init(output: Callable, deliver: Callable) -> void:
	_output = output
	_deliver = deliver


func unacked() -> int:
	return _pending.size()


func send(data: PackedByteArray, reliable: bool, now_ms: int) -> void:
	if not reliable:
		var f := PackedByteArray([0])
		f.append_array(data)
		_output.call(f)
		return
	var count := maxi(1, ceili(data.size() / float(MAX_FRAGMENT)))
	for i in count:
		var seq := _next_send
		_next_send = (_next_send + 1) & 0xFFFF
		var f := PackedByteArray([1, seq & 0xFF, seq >> 8, i, count])
		f.append_array(data.slice(i * MAX_FRAGMENT, mini((i + 1) * MAX_FRAGMENT, data.size())))
		_pending[seq] = [f, now_ms, 1]
		_output.call(f)


func receive(frame: PackedByteArray) -> void:
	if frame.is_empty():
		return
	match frame[0]:
		0:
			_deliver.call(frame.slice(1))
		2:
			if frame.size() >= 3:
				_pending.erase(frame[1] | (frame[2] << 8))
		1:
			if frame.size() < 5:
				return
			var seq: int = frame[1] | (frame[2] << 8)
			_output.call(PackedByteArray([2, frame[1], frame[2]]))
			var diff := (seq - _next_deliver) & 0xFFFF
			if diff >= 0x8000 or _received.has(seq):
				return # already delivered, or buffered
			_received[seq] = frame
			while _received.has(_next_deliver):
				var f: PackedByteArray = _received[_next_deliver]
				_received.erase(_next_deliver)
				_next_deliver = (_next_deliver + 1) & 0xFFFF
				_assembling.append_array(f.slice(5))
				if f[3] == f[4] - 1:
					var msg := _assembling
					_assembling = PackedByteArray()
					_deliver.call(msg)


## Retransmits unacknowledged fragments; call every frame.
func tick(now_ms: int) -> void:
	for seq in _pending:
		var p: Array = _pending[seq]
		if now_ms - p[1] < rto_ms:
			continue
		p[2] += 1
		if p[2] > max_retries:
			failed = true
			return
		p[1] = now_ms
		_output.call(p[0])
