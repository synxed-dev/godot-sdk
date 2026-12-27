## Flattens the design's SVG outlines (M, L, H, V, C, Z, absolute) into points.
extends RefCounted

static var _cache := {}


static func flatten(d: String) -> PackedVector2Array:
	if _cache.has(d):
		return _cache[d]
	var pts := PackedVector2Array()
	var cur := Vector2.ZERO
	var tokens := _tokens(d)
	var i := 0
	var cmd := "M"
	while i < tokens.size():
		var t: String = tokens[i]
		if t.length() == 1 and "MLHVCZmlhvcz".contains(t):
			cmd = t
			i += 1
			if cmd == "Z" or cmd == "z":
				continue
		match cmd:
			"M", "L":
				cur = Vector2(float(tokens[i]), float(tokens[i + 1]))
				i += 2
				_add(pts, cur)
			"H":
				cur = Vector2(float(tokens[i]), cur.y)
				i += 1
				_add(pts, cur)
			"V":
				cur = Vector2(cur.x, float(tokens[i]))
				i += 1
				_add(pts, cur)
			"C":
				var c1 := Vector2(float(tokens[i]), float(tokens[i + 1]))
				var c2 := Vector2(float(tokens[i + 2]), float(tokens[i + 3]))
				var e := Vector2(float(tokens[i + 4]), float(tokens[i + 5]))
				i += 6
				for s in range(1, 11):
					var tt := s / 10.0
					var u := 1.0 - tt
					_add(pts, u * u * u * cur + 3 * u * u * tt * c1 + 3 * u * tt * tt * c2 + tt * tt * tt * e)
				cur = e
			_:
				push_error("svg path command " + cmd)
				return PackedVector2Array()
	if pts.size() > 1 and pts[0].distance_squared_to(pts[pts.size() - 1]) < 1e-6:
		pts.remove_at(pts.size() - 1)
	_cache[d] = pts
	return pts


static func _add(pts: PackedVector2Array, p: Vector2) -> void:
	if pts.is_empty() or pts[pts.size() - 1].distance_squared_to(p) > 1e-6:
		pts.append(p)


static func _tokens(d: String) -> PackedStringArray:
	var out := PackedStringArray()
	var num := ""
	for ch in d:
		if "MLHVCZmlhvcz".contains(ch):
			if not num.is_empty():
				out.append(num)
				num = ""
			out.append(ch)
		elif ch == " " or ch == ",":
			if not num.is_empty():
				out.append(num)
				num = ""
		elif ch == "-" and not num.is_empty() and not num.ends_with("e"):
			out.append(num)
			num = ch
		else:
			num += ch
	if not num.is_empty():
		out.append(num)
	return out
