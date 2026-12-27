## Downloads one file, trying its addresses in order. What arrives can be read as it
## arrives (`arriving()`); once a playback reads it (commit()) the download no longer moves
## to another address. On an error, or no first byte within the time allowed, it moves to the
## next address and reports the failover. Only https addresses are used, and a file can't be
## larger than its stated size allows.
extends RefCounted

const GrowingBytes = preload("growing_bytes.gd")
const Http = preload("http.gd")
const UrlCheck = preload("url_check.gd")
const AdHosts = preload("ad_hosts.gd")

const HARD_MAX_BYTES := 20 * 1024 * 1024

var _http
var _file: Dictionary
var _first_byte_ms := 0
var _total_ms := 0
var _on_failover: Callable
var _done: Callable
var _call = null
var _index := 0
var finished := false
var _any_answered := false
var _into = null
var committed := false
## For ad audio, the host (core/host.gd) that looks each address's name up first; only
## a name whose every address is public is fetched from. Null for songs and idents.
var _resolver = null
var _lookup = null
## The checked addresses of the address being tried still to connect to, in order.
var _checked: Array = []
var _url := ""
var _paused := false
var _playing := false
var _quality_ok := true


## done(bytes: PackedByteArray or null, unavailable: bool). Unavailable is true when every
## address answered without the audio (missing, refused, not audio), so trying again won't help.
func _init(http, file: Dictionary, first_byte_ms: int, total_ms: int, on_failover: Callable, done: Callable, resolver = null) -> void:
	_http = http
	_resolver = resolver
	_file = file
	_first_byte_ms = first_byte_ms
	_total_ms = total_ms
	_on_failover = on_failover
	_done = done


## What has arrived so far from the address being tried, or null.
func arriving():
	return null if finished and not committed else _into


func commit() -> void:
	committed = true


## Its audio now plays: a stall ends it where the audio stopped, as a broken download that
## plays always has; until then a stall or a break carries on from the byte it reached.
func set_playing() -> void:
	_playing = true
	if _call != null and _call.has_method("set_playing"):
		_call.set_playing()


## Whether the quality the network chooses now is still this file's. When it isn't, a download
## not yet playing that breaks isn't carried on, nor tried at another address: it ends, and the
## engine gets it again at the quality the network chooses.
func set_quality_ok(on: bool) -> void:
	_quality_ok = on
	if _call != null and _call.has_method("set_quality_ok"):
		_call.set_quality_ok(on)


## The download waits while nobody can hear the radio, and carries on after.
func set_paused(on: bool) -> void:
	_paused = on
	if _call != null and _call.has_method("set_paused"):
		_call.set_paused(on)


func max_bytes() -> int:
	var stated := int(_file.get("size_bytes", 0))
	if stated <= 0 or stated >= HARD_MAX_BYTES:
		return HARD_MAX_BYTES
	return mini(HARD_MAX_BYTES, stated * 2 + 65536)


func start() -> void:
	_index = 0
	_try_current()


func cancel() -> void:
	if finished:
		return
	finished = true
	_stop_lookup()
	if _call != null:
		_call.cancel()
	_call = null
	if _into != null:
		_into.fail()


func _stop_lookup() -> void:
	if _lookup != null:
		_lookup.cancel()
	_lookup = null


func _addresses() -> Array:
	var a: Variant = _file.get("addresses")
	return a if typeof(a) == TYPE_ARRAY else []


func _try_current() -> void:
	if finished:
		return
	var addresses := _addresses()
	if _index >= addresses.size():
		finished = true
		# Unavailable when a server answered without the audio; with only network failures a
		# later try may work. An empty list is unavailable too.
		_done.call(null, _any_answered or addresses.is_empty())
		return
	var url: Variant = addresses[_index]
	if not UrlCheck.is_plain_https(url):
		# Never fetch audio over plain http, any other scheme, or from an address on the player's
		# own machine or network.
		_any_answered = true
		_index += 1
		_try_current()
		return
	_into = GrowingBytes.new()
	if _resolver == null:
		_open(url)
		return
	# Ad audio only from a host whose every address is public.
	var index := _index
	_lookup = _resolver.resolve(_host_of(url), func(addresses):
		if finished or index != _index:
			return
		_lookup = null
		if addresses == null:
			# No answer is the network failing, as a refused connection is.
			_on_result(Http.result(0, PackedByteArray(), true))
		elif not AdHosts.all_public(addresses):
			# Like an address that fails the name check: never fetched from, the next is tried.
			_into.fail()
			_any_answered = true
			_index += 1
			_try_current()
		else:
			_checked = _ordered(addresses)
			_open(url, _checked.pop_front()))


## The checked addresses the download connects to, IPv4 ones first, so the name's
## answer can't change between the check and the fetch. One that can't be reached gives way to the next.
static func _ordered(addresses) -> Array:
	var v4 := []
	var v6 := []
	for a in addresses:
		(v4 if AdHosts.parse(a).size() == 4 else v6).append(a)
	return v4 + v6


func _open(url: String, address := "") -> void:
	_url = url
	_call = _http.get_stream(url, _first_byte_ms, _total_ms, max_bytes(), _into, _on_result, address)
	if _paused:
		set_paused(true)
	if _playing:
		set_playing()
	if not _quality_ok:
		set_quality_ok(false)


## The host name of an address that passed the name check.
static func _host_of(url: String) -> String:
	var rest := url.substr(8)
	var end := rest.length()
	for sep in ["/", "?", "#"]:
		var at := rest.find(sep)
		if at >= 0 and at < end:
			end = at
	var authority := rest.substr(0, end)
	var colon := authority.rfind(":")
	return (authority.substr(0, colon) if colon >= 0 else authority).to_lower()


func _on_result(r: Dictionary) -> void:
	if finished or r.cancelled:
		return
	_call = null
	# Songs and idents are Ogg Opus; ad audio (the one fetch with a resolver) may also be MP3, as a partner's ad is.
	if Http.ok(r) and (GrowingBytes.looks_like_ogg(r.body) or (_resolver != null and GrowingBytes.looks_like_mp3(r.body))):
		finished = true
		_into.finish()
		_done.call(r.body, false)
		return
	_into.fail()
	if committed:
		# A playback already reads this download; it ends where the audio stopped.
		finished = true
		_done.call(null, false)
		return
	if not _quality_ok and not _playing:
		# The network now chooses the other quality: got again at that one, not here.
		finished = true
		_done.call(null, false)
		return
	if r.network_error and not _checked.is_empty():
		# The same address, at the name's next checked address.
		_into = GrowingBytes.new()
		_open(_url, _checked.pop_front())
		return
	_checked = []
	if not r.network_error:
		_any_answered = true
	# An error (a refused or failed connection too), a slow first byte or a wrong answer: the
	# next address is tried, and the failover reported. The engine fetches nothing while the device
	# has no network, so this is an address failing, not the network.
	var has_next := _index + 1 < _addresses().size()
	if has_next and _on_failover.is_valid():
		_on_failover.call(_index)
	_index += 1
	_try_current()
