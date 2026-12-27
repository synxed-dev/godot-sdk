## What a queue plays: a station, a playlist or a DJ show, by its ID. Kept as one string,
## "station:<id>", "playlist:<id>" or "show:<id>", so two can be compared with ==. "" is none.
extends RefCounted

const STATION := "station"
const PLAYLIST := "playlist"
const SHOW := "show"


static func make(kind: String, id: String) -> String:
	if id.is_empty() or not kind in [STATION, PLAYLIST, SHOW]:
		return ""
	return kind + ":" + id


static func station(id: String) -> String:
	return make(STATION, id)


static func playlist(id: String) -> String:
	return make(PLAYLIST, id)


static func show(id: String) -> String:
	return make(SHOW, id)


static func kind_of(p: String) -> String:
	var at := p.find(":")
	return p.substr(0, at) if at > 0 else ""


static func id_of(p: String) -> String:
	var at := p.find(":")
	return p.substr(at + 1) if at > 0 else ""


## The programme a queue says it plays. Queues from before playlists are stations.
static func of_queue(q: Variant) -> String:
	if typeof(q) != TYPE_DICTIONARY:
		return ""
	match q.get("kind", ""):
		"playlist":
			return playlist(q.get("playlist_id", ""))
		"show":
			return show(q.get("show_id", ""))
	return station(q.get("station_id", ""))
