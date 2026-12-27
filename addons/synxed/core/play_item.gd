## One thing to play: a song from the queue, an audio ad or a sponsor ident.
extends RefCounted

enum Kind { SONG, AD, IDENT }
## STREAMING: still downloading, with a playback reading it as it arrives.
enum Fetch { NONE, FETCHING, PREPARING, STREAMING, READY, FAILED }

var kind: Kind = Kind.SONG
var song: Dictionary = {}
var ad: Dictionary = {}
var ad_slot_id := ""
var ad_source := ""
var ident: Dictionary = {}
var sponsor_id := ""
## An ident: the sponsorship it plays under (from the queue's sponsor), and whether the radio
## went quiet while it played (then it wasn't heard whole, and isn't counted).
var sponsorship_id := ""
var cut_short := false
## Its download stopped part-way and couldn't be resumed, so it can't be heard
## to its end: never completed.
var download_cut := false
## A partner ad: the tracking events already called for it, each called once.
var tracked := {}
## The station, for an item from a station's queue; "" for a playlist or show.
var station_id := ""
var playlist_id := ""
var show_id := ""
## The queue this item came from, so nothing starts after against its valid_until.
var valid_until_ms := 0
## Position in the queue's items, for songs.
var queue_index := -1

var state: Fetch = Fetch.NONE
var quality := ""
var from_cache := false
var playback = null
var fetch = null
var ready_since := 0.0
## A song before an ad or an ident fades out over this many seconds, to
## silence at its own end; 0 for none.
var end_fade := 0.0


## Downloaded, parsed and buffered: it can start at once.
func is_ready() -> bool:
	return (state == Fetch.READY or state == Fetch.STREAMING) and playback != null and playback.is_ready()


## Downloaded, but the audio couldn't be decoded.
func prepare_failed() -> bool:
	return (state == Fetch.READY or state == Fetch.STREAMING) and (playback == null or playback.failed())


func cache_id() -> String:
	match kind:
		Kind.SONG:
			return mix_cache_id(song)
		Kind.AD:
			return "ad:" + String(ad.get("ad_id", ""))
	return "ident:" + String(ident.get("ident_id", ""))


## A song's cache ID is its track ID; each part of a DJ mix is its own file under the
## mix's one track ID, told apart by the mix's cut and the part's number together:
## "track:c{cut}:p{index}" (":p{index}" when the cut is unknown). Never by the track ID alone.
static func mix_cache_id(s: Dictionary) -> String:
	var m: Variant = s.get("mix_part")
	if typeof(m) != TYPE_DICTIONARY or int(m.get("index", 0)) <= 0:
		return s.get("track_id", "")
	if int(m.get("cut", 0)) >= 1:
		return "%s:c%d:p%d" % [s.track_id, m.cut, m.index]
	return "%s:p%d" % [s.track_id, m.index]


## Which part of a DJ mix this is, counting from 1, or 0.
func mix_part_index() -> int:
	if kind != Kind.SONG or typeof(song.get("mix_part")) != TYPE_DICTIONARY:
		return 0
	return int(song.mix_part.get("index", 0))


## The track of a mix this part plays (its track-list entry, or the part); 0 for a song.
func mix_entry() -> int:
	return entry_of(song) if kind == Kind.SONG else 0


## A song item holding what the heart needs of this one (its song and where it played), with nothing of its playback:
## kept when this item is faded out and relabelled.
func as_song_copy():
	var c = (get_script() as Script).new()
	c.kind = Kind.SONG
	c.song = song
	c.station_id = station_id
	c.playlist_id = playlist_id
	c.show_id = show_id
	c.valid_until_ms = valid_until_ms
	c.queue_index = queue_index
	return c


## A song's track ID, or a mix's ID with the track playing.
func item_key() -> String:
	return key_of(song) if kind == Kind.SONG else ""


static func entry_of(s: Dictionary) -> int:
	var m: Variant = s.get("mix_part")
	if typeof(m) != TYPE_DICTIONARY or int(m.get("index", 0)) <= 0:
		return 0
	return int(m.entry) if int(m.get("entry", 0)) > 0 else int(m.index)


static func key_of(s: Dictionary) -> String:
	var e := entry_of(s)
	return "%s:e%d" % [s.get("track_id", ""), e] if e > 0 else String(s.get("track_id", ""))


## A mix part's place, and the cut it came from, on its events.
func describe_mix(e: Dictionary) -> void:
	var index := mix_part_index()
	if index <= 0:
		return
	e.mix_part = index
	var cut := int(song.mix_part.get("cut", 0))
	if cut >= 1 and cut <= 10000:
		e.mix_cut = cut


## What was playing (station, playlist or show), on an event.
func describe(e: Dictionary) -> void:
	e.station_id = station_id
	e.playlist_id = playlist_id
	e.show_id = show_id


func track_id() -> String:
	return song.get("track_id", "") if kind == Kind.SONG else ""


func expected_seconds() -> float:
	var src: Dictionary = song if kind == Kind.SONG else (ad if kind == Kind.AD else ident)
	var ms := int(src.get("duration_ms", 0))
	return ms / 1000.0 if ms > 0 else 0.0


## The file for a quality, falling back to the other quality when it has no address.
func file(q: String) -> Dictionary:
	var src: Dictionary = song if kind == Kind.SONG else (ad if kind == Kind.AD else ident)
	var files: Variant = src.get("files")
	if typeof(files) != TYPE_DICTIONARY:
		return {}
	var chosen: Variant = files.get(file_quality(q))
	return chosen if typeof(chosen) == TYPE_DICTIONARY else {}


## The quality whose file file(q) gives: q, or the other one when q's file has no address. What
## song_started's quality names and what the cache keeps it as.
func file_quality(q: String) -> String:
	var asked := "wifi" if q == "wifi" else "mobile"
	var other := "mobile" if asked == "wifi" else "wifi"
	var src: Dictionary = song if kind == Kind.SONG else (ad if kind == Kind.AD else ident)
	var files: Variant = src.get("files")
	if typeof(files) != TYPE_DICTIONARY:
		return asked
	var chosen: Variant = files.get(asked)
	if typeof(chosen) == TYPE_DICTIONARY and typeof(chosen.get("addresses")) == TYPE_ARRAY and not (chosen.addresses as Array).is_empty():
		return asked
	return other if typeof(files.get(other)) == TYPE_DICTIONARY else asked


func release() -> void:
	if fetch != null:
		fetch.cancel()
	fetch = null
	if playback != null:
		playback.stop()
		playback.dispose()
		playback = null
	if state != Fetch.FAILED:
		state = Fetch.NONE
