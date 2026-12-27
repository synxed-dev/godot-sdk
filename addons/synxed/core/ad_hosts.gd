## Ad audio is fetched only
## from a public address. Before it is fetched its host is
## looked up, and it is refused when any address the name gives is loopback, private,
## link-local, unique-local or unspecified, in IPv4 or IPv6. The name check (url_check.gd) runs
## first and stays. The fetch connects to the
## address that was checked.
##
## It also reads when an ad's signed addresses stop working: an ad answer kept through a quiet
## spell is out of date by its own terms after that.
extends RefCounted

const NEVER := 9223372036854775807


## True when every address is one the internet can reach; false for none at all.
static func all_public(addresses: Variant) -> bool:
	if typeof(addresses) != TYPE_ARRAY and typeof(addresses) != TYPE_PACKED_STRING_ARRAY:
		return false
	if addresses.is_empty():
		return false
	for a in addresses:
		if not is_public(a):
			return false
	return true


## One address as text, IPv4 or IPv6. Anything that doesn't read as an address isn't public.
static func is_public(address: Variant) -> bool:
	if typeof(address) != TYPE_STRING:
		return false
	var b := parse(address)
	if b.size() == 4:
		return _public_v4(b, 0)
	if b.size() != 16:
		return false
	# An IPv4 address carried in IPv6 is judged as that IPv4 address: mapped (::ffff:a.b.c.d)
	# and the NAT64 prefix (64:ff9b::/96) a phone on an IPv6-only network uses.
	if _zero(b, 0, 10) and b[10] == 0xff and b[11] == 0xff:
		return _public_v4(b, 12)
	if _zero(b, 0, 8) and b[8] == 0xff and b[9] == 0xff and _zero(b, 10, 2):
		return _public_v4(b, 12) # ::ffff:0:a.b.c.d, IPv4-translated
	if b[0] == 0x00 and b[1] == 0x64 and b[2] == 0xff and b[3] == 0x9b and _zero(b, 4, 8):
		return _public_v4(b, 12)
	if _zero(b, 0, 16):
		return false # :: unspecified
	if _zero(b, 0, 15) and b[15] == 1:
		return false # ::1 loopback
	if _zero(b, 0, 12):
		return _public_v4(b, 12) # ::a.b.c.d, the old IPv4-compatible form
	if b[0] == 0x20 and b[1] == 0x02:
		return _public_v4(b, 2) # 2002::/16 6to4 carries an IPv4 address
	if b[0] == 0x00 and b[1] == 0x64 and b[2] == 0xff and b[3] == 0x9b and b[4] == 0x00 and b[5] == 0x01:
		return false # 64:ff9b:1::/48 local-use NAT64
	if b[0] == 0x20 and b[1] == 0x01 and b[2] == 0 and b[3] == 0:
		return false # 2001::/32 Teredo, a tunnel to anywhere
	if b[0] == 0xff:
		return false # ff00::/8 multicast
	if (b[0] & 0xfe) == 0xfc:
		return false # fc00::/7 unique-local
	if b[0] == 0xfe and (b[1] & 0xc0) == 0x80:
		return false # fe80::/10 link-local
	if b[0] == 0xfe and (b[1] & 0xc0) == 0xc0:
		return false # fec0::/10 site-local, the old private range
	return true


static func _public_v4(b: PackedByteArray, at: int) -> bool:
	var x := b[at]
	var y := b[at + 1]
	if x == 0:
		return false # 0.0.0.0/8 unspecified
	if x == 127:
		return false # loopback
	if x == 10:
		return false # private
	if x == 172 and (y & 0xf0) == 16:
		return false # 172.16.0.0/12 private
	if x == 192 and y == 168:
		return false # private
	if x == 169 and y == 254:
		return false # link-local
	if x == 100 and (y & 0xc0) == 64:
		return false # 100.64.0.0/10 shared (carrier) private
	var z := b[at + 2]
	if x == 192 and y == 0 and z == 0:
		return false # 192.0.0.0/24 protocol assignments
	if x == 192 and y == 0 and z == 2:
		return false # 192.0.2.0/24 documentation
	if x == 198 and y == 51 and z == 100:
		return false # 198.51.100.0/24 documentation
	if x == 203 and y == 0 and z == 113:
		return false # 203.0.113.0/24 documentation
	if x == 192 and y == 88 and z == 99:
		return false # 192.88.99.0/24, the old 6to4 relay
	# 198.18.0.0/15 (benchmarking) stays allowed: VPN apps in "fake-ip" mode answer every name there.
	if x >= 224:
		return false # multicast, reserved and broadcast
	return true


static func _zero(b: PackedByteArray, from: int, count: int) -> bool:
	for i in range(from, from + count):
		if b[i] != 0:
			return false
	return true


## An address's bytes: 4 for IPv4, 16 for IPv6, none when it doesn't read as either.
static func parse(text: String) -> PackedByteArray:
	var s := text.strip_edges()
	if s.begins_with("[") and s.ends_with("]"):
		s = s.substr(1, s.length() - 2)
	var zone := s.find("%")
	if zone >= 0:
		s = s.substr(0, zone)
	if s.contains(":"):
		return _parse_v6(s)
	return _parse_v4(s)


static func _parse_v4(s: String) -> PackedByteArray:
	var parts := s.split(".")
	if parts.size() != 4:
		return PackedByteArray()
	var out := PackedByteArray()
	for p in parts:
		if p.is_empty() or p.length() > 3 or not p.is_valid_int() or p.begins_with("-") or p.begins_with("+"):
			return PackedByteArray()
		var n := p.to_int()
		if n < 0 or n > 255:
			return PackedByteArray()
		out.append(n)
	return out


static func _parse_v6(s: String) -> PackedByteArray:
	var head_text := s
	var tail_text := ""
	var gap := s.find("::")
	if gap >= 0:
		if s.find("::", gap + 1) >= 0:
			return PackedByteArray()
		head_text = s.substr(0, gap)
		tail_text = s.substr(gap + 2)
	var head := _groups(head_text)
	var tail := _groups(tail_text)
	if head == null or tail == null:
		return PackedByteArray()
	var count: int = head.size() + tail.size()
	if (gap < 0 and count != 16) or (gap >= 0 and count > 14):
		return PackedByteArray()
	var out := PackedByteArray(head)
	out.resize(16 - tail.size())
	out.append_array(tail)
	return out


## The bytes of colon-separated groups, the last of which may be an IPv4 address; null if bad.
static func _groups(s: String) -> Variant:
	var out := PackedByteArray()
	if s.is_empty():
		return out
	var parts := s.split(":")
	for i in parts.size():
		var p := parts[i]
		if i == parts.size() - 1 and p.contains("."):
			var v4 := _parse_v4(p)
			if v4.is_empty():
				return null
			out.append_array(v4)
			continue
		if p.is_empty() or p.length() > 4 or not p.is_valid_hex_number(false):
			return null
		var n := p.hex_to_int()
		out.append((n >> 8) & 0xff)
		out.append(n & 0xff)
	return out


## When an ad's signed address stops working, in Unix ms, or NEVER when the address doesn't say.
## Reads a CloudFront signature's `Expires` and an S3 one's `X-Amz-Date` with `X-Amz-Expires`.
static func signed_until_ms(url: Variant) -> int:
	if typeof(url) != TYPE_STRING:
		return NEVER
	var q: int = url.find("?")
	if q < 0:
		return NEVER
	var amz_date := ""
	var amz_seconds := -1
	var expires := -1
	var query: String = url.substr(q + 1)
	var hash := query.find("#")
	if hash >= 0:
		query = query.substr(0, hash)
	for pair in query.split("&"):
		var eq := pair.find("=")
		if eq <= 0:
			continue
		var name := pair.substr(0, eq)
		var value := pair.substr(eq + 1)
		if name == "Expires" and _digits(value, 15):
			expires = value.to_int()
		elif name == "X-Amz-Expires" and _digits(value, 9):
			amz_seconds = value.to_int()
		elif name == "X-Amz-Date":
			amz_date = value
	if expires >= 0:
		return expires * 1000
	if not amz_date.is_empty() and amz_seconds >= 0:
		var at := _amz_date_ms(amz_date)
		if at >= 0:
			return at + amz_seconds * 1000
	return NEVER


## An ad's file is out of date once none of its addresses works any more: a fetch moves on to the
## next address, so the latest counts.
static func file_signed_until_ms(file: Variant) -> int:
	if typeof(file) != TYPE_DICTIONARY or typeof(file.get("addresses")) != TYPE_ARRAY or file.addresses.is_empty():
		return NEVER
	var latest := -1
	for a in file.addresses:
		latest = maxi(latest, signed_until_ms(a))
	return latest


static func _digits(s: String, most: int) -> bool:
	if s.is_empty() or s.length() > most:
		return false
	for i in s.length():
		var c := s.unicode_at(i)
		if c < 48 or c > 57:
			return false
	return true


## "yyyymmddThhmmssZ" in Unix ms, or -1.
static func _amz_date_ms(s: String) -> int:
	if s.length() != 16 or s[8] != "T" or s[15] != "Z":
		return -1
	var d := s.substr(0, 8)
	var t := s.substr(9, 6)
	if not _digits(d, 8) or not _digits(t, 6):
		return -1
	var parts := {"year": d.substr(0, 4).to_int(), "month": d.substr(4, 2).to_int(), "day": d.substr(6, 2).to_int(),
		"hour": t.substr(0, 2).to_int(), "minute": t.substr(2, 2).to_int(), "second": t.substr(4, 2).to_int()}
	if parts.month < 1 or parts.month > 12 or parts.day < 1 or parts.day > 31 or parts.hour > 23 or parts.minute > 59 or parts.second > 60:
		return -1
	return Time.get_unix_time_from_datetime_dict(parts) * 1000
