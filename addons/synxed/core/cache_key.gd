## The cache's own key, held by the session (`Session.cache_key`).
##
## The cache's own key is 32 random bytes. On the device it is kept only wrapped with AES-256-GCM
## under the session's cache key, which the server gives every session of this install of this
## game. Without a session, then, the cache can't be read. Godot has no AES-GCM of its own, so the
## mode is built here on its AES block: the data is one 32-byte key, so speed doesn't matter.
extends RefCounted

## "SXK1", then the 12-byte nonce, the 32-byte key sealed, and the 16-byte tag.
const MAGIC := "SXK1"
const WRAPPED_SIZE := 4 + 12 + 32 + 16
## Bound into the tag, so the wrapped key is only ever read as this.
const AAD := "synxed device cache key v1"
const _INFO_ENC := "synxed cache aes"
const _INFO_MAC := "synxed cache mac"


## A fresh random cache key.
static func make_key() -> PackedByteArray:
	return Crypto.new().generate_random_bytes(32)


## The cache key wrapped under the session's key: what is kept on the device.
static func wrap(session_key: PackedByteArray, cache_key: PackedByteArray) -> PackedByteArray:
	assert(session_key.size() == 32 and cache_key.size() == 32)
	var nonce := Crypto.new().generate_random_bytes(12)
	var out := MAGIC.to_ascii_buffer()
	out.append_array(nonce)
	out.append_array(gcm_seal(session_key, nonce, cache_key, AAD.to_utf8_buffer()))
	return out


## The cache key, or an empty array when the wrapped form is damaged or the session's key isn't
## the one it was wrapped under.
static func unwrap(session_key: PackedByteArray, wrapped: PackedByteArray) -> PackedByteArray:
	if session_key.size() != 32 or wrapped.size() != WRAPPED_SIZE or wrapped.slice(0, 4) != MAGIC.to_ascii_buffer():
		return PackedByteArray()
	var plain := gcm_open(session_key, wrapped.slice(4, 16), wrapped.slice(16), AAD.to_utf8_buffer())
	return plain if plain.size() == 32 else PackedByteArray()


## The 64 bytes the track cache uses (32 for AES, 32 for its MAC), drawn from the cache key.
static func cache_keys(cache_key: PackedByteArray) -> PackedByteArray:
	var c := Crypto.new()
	var out := c.hmac_digest(HashingContext.HASH_SHA256, cache_key, _INFO_ENC.to_utf8_buffer())
	out.append_array(c.hmac_digest(HashingContext.HASH_SHA256, cache_key, _INFO_MAC.to_utf8_buffer()))
	return out


## The session's cache_key: 32 bytes from 43 characters of base64url without padding, or empty.
static func from_base64url(s: String) -> PackedByteArray:
	if not RegEx.create_from_string("^[A-Za-z0-9_-]{43}$").search(s):
		return PackedByteArray()
	var std := s.replace("-", "+").replace("_", "/") + "="
	var out := Marshalls.base64_to_raw(std)
	return out if out.size() == 32 else PackedByteArray()


# ---- AES-256-GCM (NIST SP 800-38D), 96-bit nonce, 128-bit tag ----

## The ciphertext followed by its 16-byte tag.
static func gcm_seal(key: PackedByteArray, nonce: PackedByteArray, plain: PackedByteArray, aad: PackedByteArray) -> PackedByteArray:
	assert(key.size() == 32 and nonce.size() == 12)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_ECB_ENCRYPT, key)
	var h := aes.update(_zero(16))
	var j0 := nonce.duplicate()
	j0.append_array(PackedByteArray([0, 0, 0, 1]))
	var cipher := _ctr(aes, j0, plain)
	var tag := _xor(aes.update(j0), _ghash(h, aad, cipher))
	aes.finish()
	cipher.append_array(tag)
	return cipher


## The plain bytes, or an empty array when the tag doesn't match.
static func gcm_open(key: PackedByteArray, nonce: PackedByteArray, sealed: PackedByteArray, aad: PackedByteArray) -> PackedByteArray:
	if key.size() != 32 or nonce.size() != 12 or sealed.size() < 16:
		return PackedByteArray()
	var cipher := sealed.slice(0, sealed.size() - 16)
	var tag := sealed.slice(sealed.size() - 16)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_ECB_ENCRYPT, key)
	var h := aes.update(_zero(16))
	var j0 := nonce.duplicate()
	j0.append_array(PackedByteArray([0, 0, 0, 1]))
	var want := _xor(aes.update(j0), _ghash(h, aad, cipher))
	var diff := 0
	for i in 16:
		diff |= want[i] ^ tag[i]
	if diff != 0:
		aes.finish()
		return PackedByteArray()
	var plain := _ctr(aes, j0, cipher)
	aes.finish()
	return plain


static func _ctr(aes: AESContext, j0: PackedByteArray, data: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	var counter := j0.duplicate()
	var at := 0
	while at < data.size():
		_inc32(counter)
		var stream := aes.update(counter)
		var n := mini(16, data.size() - at)
		for i in n:
			out.append(data[at + i] ^ stream[i])
		at += n
	return out


static func _inc32(block: PackedByteArray) -> void:
	for i in range(15, 11, -1):
		block[i] = (block[i] + 1) & 0xff
		if block[i] != 0:
			return


static func _ghash(h: PackedByteArray, aad: PackedByteArray, cipher: PackedByteArray) -> PackedByteArray:
	var y := _zero(16)
	for part: PackedByteArray in [aad, cipher]:
		var at := 0
		while at < part.size():
			var block := part.slice(at, at + 16)
			block.resize(16) # the last block padded with zeros
			y = _mul(_xor(y, block), h)
			at += 16
	var lengths := _be64(aad.size() * 8)
	lengths.append_array(_be64(cipher.size() * 8))
	return _mul(_xor(y, lengths), h)


## Multiplication in GF(2^128) as GCM defines it (bits taken most significant first).
static func _mul(x: PackedByteArray, y: PackedByteArray) -> PackedByteArray:
	var z := _zero(16)
	var v := y.duplicate()
	for i in 128:
		if (x[i >> 3] >> (7 - (i & 7))) & 1:
			for j in 16:
				z[j] ^= v[j]
		var lsb := v[15] & 1
		for j in range(15, 0, -1):
			v[j] = ((v[j] >> 1) | ((v[j - 1] & 1) << 7)) & 0xff
		v[0] = v[0] >> 1
		if lsb:
			v[0] ^= 0xe1
	return z


static func _xor(a: PackedByteArray, b: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(a.size())
	for i in a.size():
		out[i] = a[i] ^ b[i]
	return out


static func _zero(n: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n)
	out.fill(0)
	return out


static func _be64(v: int) -> PackedByteArray:
	var out := PackedByteArray()
	for i in range(7, -1, -1):
		out.append((v >> (i * 8)) & 0xff)
	return out
