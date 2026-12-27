## A QR code of the Hub link, made by the player itself (no dependency). Byte mode,
## error correction level M, versions 1 to 10 (up to 213 bytes; a link is about 60). Follows
## ISO/IEC 18004: the data and its Reed-Solomon codewords interleaved by block, the function
## patterns, and the mask with the lowest penalty.
extends RefCounted

## Level M, per version 1 to 10: EC codewords per block, and the data codewords of each block.
const BLOCKS := [
	[10, [16]],
	[16, [28]],
	[26, [44]],
	[18, [32, 32]],
	[24, [43, 43]],
	[16, [27, 27, 27, 27]],
	[18, [31, 31, 31, 31]],
	[22, [38, 38, 39, 39]],
	[22, [36, 36, 36, 37, 37]],
	[26, [43, 43, 43, 43, 44]],
]
const ALIGN := [[], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]]
const MAX_VERSION := 10

static var _exp := PackedInt32Array()
static var _log := PackedInt32Array()


# GF(256) with the QR polynomial x^8 + x^4 + x^3 + x^2 + 1.
static func _tables() -> void:
	if not _exp.is_empty():
		return
	_exp.resize(512)
	_log.resize(256)
	var x := 1
	for i in 255:
		_exp[i] = x
		_log[x] = i
		x <<= 1
		if x & 0x100:
			x ^= 0x11d
	for i in range(255, 512):
		_exp[i] = _exp[i - 255]


static func _mul(a: int, b: int) -> int:
	if a == 0 or b == 0:
		return 0
	return _exp[_log[a] + _log[b]]


## The Reed-Solomon codewords for data: the remainder of data·x^n divided by the generator of degree n.
static func rs_ecc(data: Array, n: int) -> Array:
	_tables()
	# The generator (x - α^0)(x - α^1)...(x - α^(n-1)), highest power first without its leading 1.
	var gen := []
	gen.resize(n)
	gen.fill(0)
	gen[n - 1] = 1
	var root := 1
	for i in n:
		for j in n:
			gen[j] = _mul(gen[j], root)
			if j + 1 < n:
				gen[j] = gen[j] ^ gen[j + 1]
		root = _mul(root, 2)
	var rem := []
	rem.resize(n)
	rem.fill(0)
	for b in data:
		var f: int = int(b) ^ int(rem.pop_front())
		rem.append(0)
		for j in n:
			rem[j] = rem[j] ^ _mul(gen[j], f)
	return rem


static func _capacity(v: int) -> int:
	var cap := 0
	for n in BLOCKS[v - 1][1]:
		cap += n
	return cap


## The codewords for version v: mode, count, bytes, terminator, padding, then the EC codewords, interleaved.
static func codewords(bytes: PackedByteArray, v: int) -> Array:
	var ec: int = BLOCKS[v - 1][0]
	var blocks: Array = BLOCKS[v - 1][1]
	var cap := _capacity(v)
	var bits := PackedByteArray()
	var put := func(val: int, length: int) -> void:
		for i in range(length - 1, -1, -1):
			bits.append((val >> i) & 1)
	put.call(0b0100, 4)
	put.call(bytes.size(), 8 if v < 10 else 16)
	for b in bytes:
		put.call(b, 8)
	put.call(0, mini(4, cap * 8 - bits.size()))
	put.call(0, (8 - bits.size() % 8) % 8)
	var data := []
	for i in range(0, bits.size(), 8):
		var byte := 0
		for k in 8:
			byte = (byte << 1) | bits[i + k]
		data.append(byte)
	var pad := 0xec
	while data.size() < cap:
		data.append(pad)
		pad = 0x11 if pad == 0xec else 0xec
	var split := []
	var at := 0
	var longest := 0
	for n in blocks:
		split.append(data.slice(at, at + n))
		at += n
		longest = maxi(longest, n)
	var eccs := []
	for b in split:
		eccs.append(rs_ecc(b, ec))
	var out := []
	for i in longest:
		for b in split:
			if i < b.size():
				out.append(b[i])
	for i in ec:
		for e in eccs:
			out.append(e[i])
	return out


## The smallest version that holds n bytes at level M, or 0 when none up to version 10 does.
static func version_for(n: int) -> int:
	for v in range(1, MAX_VERSION + 1):
		if 4 + (8 if v < 10 else 16) + 8 * n <= _capacity(v) * 8:
			return v
	return 0


## The 15 format bits for level M and a mask (BCH with 0x537, then XOR 0x5412).
static func format_bits(mask: int) -> int:
	return Grid.format_bits(mask)


class Grid extends RefCounted:
	var v := 1
	var size := 21
	var m := []
	var fn := []

	static func _mask_bit(mask: int, x: int, y: int) -> bool:
		match mask:
			0:
				return (x + y) % 2 == 0
			1:
				return y % 2 == 0
			2:
				return x % 3 == 0
			3:
				return (x + y) % 3 == 0
			4:
				return (x / 3 + y / 2) % 2 == 0
			5:
				return (x * y) % 2 + (x * y) % 3 == 0
			6:
				return ((x * y) % 2 + (x * y) % 3) % 2 == 0
		return ((x + y) % 2 + (x * y) % 3) % 2 == 0


	static func format_bits(mask: int) -> int:
		var data := (0b00 << 3) | mask
		var rem := data
		for i in 10:
			rem = (rem << 1) ^ ((rem >> 9) * 0x537)
		return ((data << 10) | rem) ^ 0x5412

	func _init(version: int) -> void:
		v = version
		size = v * 4 + 17
		for y in size:
			var row := []
			row.resize(size)
			row.fill(false)
			m.append(row)
			var frow := row.duplicate()
			fn.append(frow)

	func put(x: int, y: int, dark: bool) -> void:
		m[y][x] = dark
		fn[y][x] = true

	func function_patterns() -> void:
		var s := size
		for i in s:
			put(6, i, i % 2 == 0)
			put(i, 6, i % 2 == 0)
		for c in [Vector2i(3, 3), Vector2i(s - 4, 3), Vector2i(3, s - 4)]:
			for dy in range(-4, 5):
				for dx in range(-4, 5):
					var x: int = c.x + dx
					var y: int = c.y + dy
					var d := maxi(absi(dx), absi(dy))
					if x >= 0 and x < s and y >= 0 and y < s:
						put(x, y, d != 2 and d != 4)
		var pos: Array = ALIGN[v - 1]
		var last := pos.size() - 1
		for i in pos.size():
			for j in pos.size():
				if (i == 0 and j == 0) or (i == 0 and j == last) or (i == last and j == 0):
					continue
				for dy in range(-2, 3):
					for dx in range(-2, 3):
						put(pos[i] + dx, pos[j] + dy, maxi(absi(dx), absi(dy)) != 1)
		format(0) # reserves the format areas; drawn again with the chosen mask
		if v >= 7:
			var rem := v
			for i in 12:
				rem = (rem << 1) ^ ((rem >> 11) * 0x1f25)
			var bits := (v << 12) | rem
			for i in 18:
				var dark := ((bits >> i) & 1) == 1
				var a := s - 11 + i % 3
				var b := i / 3
				put(a, b, dark)
				put(b, a, dark)

	func format(mask: int) -> void:
		var bits: int = format_bits(mask)
		var s := size
		for i in range(0, 6):
			put(8, i, (bits >> i) & 1 == 1)
		put(8, 7, (bits >> 6) & 1 == 1)
		put(8, 8, (bits >> 7) & 1 == 1)
		put(7, 8, (bits >> 8) & 1 == 1)
		for i in range(9, 15):
			put(14 - i, 8, (bits >> i) & 1 == 1)
		for i in 8:
			put(s - 1 - i, 8, (bits >> i) & 1 == 1)
		for i in range(8, 15):
			put(8, s - 15 + i, (bits >> i) & 1 == 1)
		put(8, s - 8, true)

	func place(data: Array) -> void:
		var s := size
		var i := 0
		var total := data.size() * 8
		var right := s - 1
		while right >= 1:
			if right == 6:
				right = 5
			for vert in s:
				for j in 2:
					var x := right - j
					var up := ((right + 1) & 2) == 0
					var y := s - 1 - vert if up else vert
					if fn[y][x]:
						continue
					# The remainder bits after the last codeword stay light.
					m[y][x] = i < total and ((int(data[i >> 3]) >> (7 - (i & 7))) & 1) == 1
					i += 1
			right -= 2

	func masked(mask: int) -> Array:
		var out := []
		for y in size:
			var row := []
			row.resize(size)
			for x in size:
				row[x] = m[y][x] if fn[y][x] else (m[y][x] != _mask_bit(mask, x, y))
			out.append(row)
		return out


## The penalty of a finished matrix (ISO/IEC 18004 7.8.3: N1 = 3, N2 = 3, N3 = 40, N4 = 10).
static func penalty(m: Array) -> int:
	var s := m.size()
	var p := 0
	var lines := []
	for row in m:
		lines.append(row)
	for x in s:
		var col := []
		for y in s:
			col.append(m[y][x])
		lines.append(col)
	var finder := [true, false, true, true, true, false, true]
	for line in lines:
		var run := 1
		for i in range(1, s + 1):
			if i < s and line[i] == line[i - 1]:
				run += 1
			else:
				if run >= 5:
					p += 3 + run - 5
				run = 1
		# 1:1:3:1:1 with four light modules on one side (outside the code counts as light).
		for i in range(0, s - 6):
			var hit := true
			for k in 7:
				if line[i + k] != finder[k]:
					hit = false
					break
			if not hit:
				continue
			var before := true
			var after := true
			for k in range(1, 5):
				if i - k >= 0 and line[i - k]:
					before = false
				if i + 6 + k < s and line[i + 6 + k]:
					after = false
			if before:
				p += 40
			if after:
				p += 40
	for y in s - 1:
		for x in s - 1:
			var c: bool = m[y][x]
			if m[y][x + 1] == c and m[y + 1][x] == c and m[y + 1][x + 1] == c:
				p += 3
	var dark := 0
	for row in m:
		for d in row:
			if d:
				dark += 1
	var total := s * s
	p += (ceili(absf(dark * 20.0 - total * 10.0) / total) - 1) * 10
	return p


## The QR code of text (UTF-8, byte mode, level M), with the lowest-penalty mask, or the given one:
## {matrix (rows of bools, true is dark), version, mask}. Empty when the text is too long for version 10.
static func encode(text: String, force_mask := -1) -> Dictionary:
	var bytes := text.to_utf8_buffer()
	var v := version_for(bytes.size())
	if v == 0:
		return {}
	var g := Grid.new(v)
	g.function_patterns()
	g.place(codewords(bytes, v))
	var best := {}
	for mask in 8:
		if force_mask >= 0 and mask != force_mask:
			continue
		g.format(mask)
		var matrix := g.masked(mask)
		var pen := penalty(matrix)
		if best.is_empty() or pen < best.p:
			best = {"matrix": matrix, "mask": mask, "p": pen}
	return {"matrix": best.matrix, "version": v, "mask": best.mask}
