class_name GuildAssign
extends RefCounted

## Crossroads assignment, identical to the server (TECH_SPEC §7.2), checked
## against contracts/testvectors/assignment.json.

const BUCKETS := 10000


## Returns [alloc_bucket, variant_bucket].
static func hash_buckets(salt: String, player_id: String) -> Array:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update((salt + ":" + player_id).to_utf8_buffer())
	var d := h.finish()
	return [_mod(d, 0), _mod(d, 8)]


# uint64 big-endian of 8 bytes, mod 10000, without overflowing signed ints.
static func _mod(d: PackedByteArray, off: int) -> int:
	var v := 0
	for i in 8:
		v = (v * 256 + d[off + i]) % BUCKETS
	return v


## The variant ID, or "" when outside the allocation. variants: [[id, weight], …]
static func assign(salt: String, player_id: String, allocation_pct: float, variants: Array) -> String:
	var b := hash_buckets(salt, player_id)
	if b[0] >= allocation_pct * 100.0:
		return ""
	var cum := 0
	for v in variants:
		cum += int(v[1])
		if b[1] < cum:
			return str(v[0])
	return ""


## Dotted versions compared numerically; "1.5.0-beta" ≥ "1.4.0" and < "1.5.0".
static func compare_versions(a: String, b: String) -> int:
	var pa := _split(a)
	var pb := _split(b)
	for i in maxi(pa[0].size(), pb[0].size()):
		var x: int = pa[0][i] if i < pa[0].size() else 0
		var y: int = pb[0][i] if i < pb[0].size() else 0
		if x != y:
			return -1 if x < y else 1
	if pa[1] == pb[1]:
		return 0
	if pa[1] == "":
		return 1
	if pb[1] == "":
		return -1
	return -1 if pa[1] < pb[1] else 1


static func _split(v: String) -> Array:
	v = v.strip_edges().trim_prefix("v")
	var pre := ""
	for sep in ["-", "+"]:
		var i := v.find(sep)
		if i >= 0:
			pre = v.substr(i + 1)
			v = v.substr(0, i)
			break
	var nums := []
	for p in v.split("."):
		nums.append(int(p) if p.is_valid_int() else 0)
	return [nums, pre]
