# The radio API's request and answer types.
# Generated; never edited by hand.
# Each type is a table of field: [kind, required]. A kind is int, float, bool or
# string, "@Type" for an object, or "[]kind" for an array of kind.
extends RefCounted


const AD_REPORT_REASON := ["offensive", "not_for_my_age", "misleading_or_scam", "too_loud", "something_else"]


const TYPES := {
	"StartSessionRequest": {"game_key": ["string", true], "install_id": ["string", true], "platform": ["string", true], "sdk_version": ["string", true], "station_id": ["string", false], "surface": ["string", false], "resume": ["string", false], "played": ["int", false], "recently_played": ["[]string", false], "ads_heard_today": ["int", false], "utc_offset_minutes": ["int", false], "songs_since_ad": ["int", false]},
	"ImageFile": {"addresses": ["[]string", true]},
	"Image": {"small": ["@ImageFile", true], "large": ["@ImageFile", true]},
	"LookColours": {"background": ["string", true], "surface": ["string", true], "text": ["string", true], "accent": ["string", true]},
	"LookImageSizes": {"small_url": ["string", false], "large_url": ["string", false]},
	"LookImages": {"logo": ["@LookImageSizes", false], "background": ["@LookImageSizes", false]},
	"LookSkin": {"colours": ["@LookColours", true]},
	"StationSponsor": {"sponsor_id": ["string", true], "name": ["string", true], "display_name": ["string", true], "artwork_url": ["string", false], "artwork": ["@Image", false], "skin": ["@LookSkin", true]},
	"Cover": {"small": ["@ImageFile", true], "large": ["@ImageFile", true]},
	"StationSummary": {"id": ["string", true], "name": ["string", true], "genre": ["string", true], "sponsor": ["@StationSponsor", false], "cover": ["@Cover", false], "mark": ["@ImageFile", false], "version": ["string", false]},
	"PlaylistSummary": {"id": ["string", true], "name": ["string", true], "track_count": ["int", true], "cover": ["@Cover", false], "version": ["string", false]},
	"ShowSummary": {"id": ["string", true], "name": ["string", true], "genre_line": ["string", true], "cover": ["@Cover", false], "version": ["string", false]},
	"AudioFile": {"size_bytes": ["int", true], "addresses": ["[]string", true]},
	"SongFiles": {"mobile": ["@AudioFile", true], "wifi": ["@AudioFile", true]},
	"SongLinks": {"spotify": ["string", true], "apple_music": ["string", true], "youtube": ["string", true]},
	"MixPart": {"index": ["int", true], "count": ["int", true], "overlap_ms": ["int", true], "entry": ["int", false], "cut": ["int", false]},
	"Song": {"track_id": ["string", true], "title": ["string", true], "artist": ["string", true], "duration_ms": ["int", true], "files": ["@SongFiles", true], "links": ["@SongLinks", true], "cover": ["@Cover", false], "share_url": ["string", false], "mix_part": ["@MixPart", false], "genre": ["string", false], "language": ["string", false]},
	"AudioFiles": {"mobile": ["@AudioFile", true], "wifi": ["@AudioFile", true]},
	"AdTracking": {"impression": ["[]string", false], "start": ["[]string", false], "first_quartile": ["[]string", false], "midpoint": ["[]string", false], "third_quartile": ["[]string", false], "complete": ["[]string", false], "click": ["[]string", false], "error": ["[]string", false], "partner_ad_id": ["string", false]},
	"AdAboutFact": {"kind": ["string", true], "text": ["string", true]},
	"AdAbout": {"facts": ["[]@AdAboutFact", true]},
	"AudioAd": {"ad_id": ["string", true], "advertiser": ["string", true], "duration_ms": ["int", true], "files": ["@AudioFiles", true], "image": ["@Image", false], "click_url": ["string", false], "tracking": ["@AdTracking", false], "about": ["@AdAbout", false]},
	"ClientAd": {"about": ["@AdAbout", false], "adapter": ["string", true], "placement": ["string", true], "key": ["string", false], "test": ["bool", false]},
	"AskAd": {"timeout_ms": ["int", true]},
	"AdFill": {"kind": ["string", true], "source": ["string", true], "audio": ["@AudioAd", false], "client": ["@ClientAd", false], "ask": ["@AskAd", false]},
	"AdSlot": {"id": ["string", true], "fill": ["[]@AdFill", true]},
	"QueueItem": {"type": ["string", true], "song": ["@Song", false], "ad_slot": ["@AdSlot", false]},
	"SponsorIdent": {"ident_id": ["string", true], "duration_ms": ["int", true], "files": ["@AudioFiles", true]},
	"QueueSponsor": {"sponsor_id": ["string", true], "name": ["string", true], "display_name": ["string", true], "artwork_url": ["string", false], "artwork": ["@Image", false], "skin": ["@LookSkin", true], "sponsorship_id": ["string", true], "idents": ["[]@SponsorIdent", true], "ident_gap_minutes": ["int", true]},
	"Queue": {"kind": ["string", true], "station_id": ["string", true], "playlist_id": ["string", false], "show_id": ["string", false], "shuffle": ["bool", false], "switch_charged": ["bool", false], "resume": ["string", false], "version": ["string", false], "valid_until": ["string", true], "items": ["[]@QueueItem", true], "sponsor": ["@QueueSponsor", false], "genre": ["string", false], "language": ["string", false]},
	"LookV1LookFont": {"scale": ["float", false]},
	"LookV1Look": {"colours": ["@LookColours", true], "font": ["@LookV1LookFont", true], "artwork": ["@LookImages", false], "skin": ["@LookSkin", false], "avatar_url": ["string", false], "avatar": ["@LookImageSizes", false]},
	"LookV1LayoutAvatarCorner": {"portrait": ["string", false], "landscape": ["string", false]},
	"LookV1Layout": {"kind": ["string", true], "size": ["string", true], "position": ["string", true], "tab_edge": ["string", true], "stations_view": ["string", true], "avatar_corner": ["@LookV1LayoutAvatarCorner", false]},
	"LookV1": {"version": ["int", true], "look": ["@LookV1Look", true], "layout": ["@LookV1Layout", true]},
	"Settings": {"brand_label": ["string", true], "skips_per_hour": ["int", true], "kids_mode": ["bool", true], "radio_on": ["bool", true], "radio_off_reason": ["string", false], "starts_on": ["bool", true], "first_byte_timeout_ms": ["int", true], "ad_fill_timeout_ms": ["int", true], "look": ["@LookV1", true], "crossfade_ms": ["int", true], "radio_volume": ["float", true], "mini_player_seconds": ["int", true], "tab_edge": ["string", true], "silence_seconds": ["int", true], "idle_seconds": ["int", true], "events_interval_seconds": ["int", true], "cache_days": ["int", true], "quality_mobile_data": ["string", true], "quality_wifi": ["string", true], "gdpr_by_country": ["bool", false]},
	"Session": {"session_token": ["string", true], "hub_linked": ["bool", false], "cache_key": ["string", true], "session_expires_at": ["string", true], "test": ["bool", true], "server_time": ["string", true], "stations": ["[]@StationSummary", true], "playlists": ["[]@PlaylistSummary", true], "shows": ["[]@ShowSummary", true], "queue": ["@Queue", true], "removed_track_ids": ["[]string", true], "settings": ["@Settings", true]},
	"QueueRequest": {"session_token": ["string", true], "station_id": ["string", false], "playlist_id": ["string", false], "show_id": ["string", false], "shuffle": ["bool", false], "resume": ["string", false], "played": ["int", false], "songs_since_ad": ["int", false], "recently_played": ["[]string", false], "ads_heard_today": ["int", false], "utc_offset_minutes": ["int", false]},
	"QueueResponse": {"server_time": ["string", true], "queue": ["@Queue", true], "removed_track_ids": ["[]string", true], "settings": ["@Settings", true]},
	"AdReportRequest": {"session_token": ["string", true], "ad_slot_id": ["string", true], "source": ["string", true], "ad_id": ["string", false], "partner_ad_id": ["string", false], "advertiser": ["string", false], "station_id": ["string", false], "reason": ["string", true]},
	"AdPrivacy": {"gdpr_applies": ["int", false], "tc_string": ["string", false], "gpp_string": ["string", false], "gpp_sid": ["string", false], "us_privacy": ["string", false], "ad_id": ["string", false], "ad_id_kind": ["string", false], "limit_ad_tracking": ["bool", false]},
	"AdAskRequest": {"session_token": ["string", true], "ad_slot_id": ["string", true], "station_id": ["string", false], "user_agent": ["string", false], "language": ["string", false], "privacy": ["@AdPrivacy", false]},
	"AdAskResponse": {"audio": ["@AudioAd", false]},
	"LinkCodeRequest": {"session_token": ["string", true]},
	"LinkCode": {"code": ["string", true], "expires_at": ["string", true], "link": ["string", true]},
	"SessionHubLinkRequest": {"session_token": ["string", true]},
	"SessionHubLink": {"linked": ["bool", true]},
	"ErrorError": {"code": ["string", true], "message": ["string", true]},
	"Error": {"error": ["@ErrorError", true]},
}


## An answer as the contract's type: exactly its fields, each of its type. A missing or
## wrongly typed field reads as empty ("", 0, 0.0, false, [] or null for an object).
static func read(type_name: String, value: Variant) -> Variant:
	if typeof(value) != TYPE_DICTIONARY or not TYPES.has(type_name):
		return null
	var fields: Dictionary = TYPES[type_name]
	var out := {}
	for name in fields:
		out[name] = _read_kind(fields[name][0], value.get(name))
	return out


static func _read_kind(kind: String, v: Variant) -> Variant:
	if kind.begins_with("[]"):
		var list := []
		if typeof(v) == TYPE_ARRAY:
			for x in v:
				var item = _read_kind(kind.substr(2), x)
				# An element that isn't what the contract says (an object that is null) is left out.
				if item != null:
					list.append(item)
		return list
	if kind.begins_with("@"):
		return read(kind.substr(1), v)
	match kind:
		"string":
			return v if typeof(v) == TYPE_STRING else ""
		"int":
			if typeof(v) == TYPE_FLOAT and is_finite(v) and absf(v) < 9.0e15:
				return int(v)
			return v if typeof(v) == TYPE_INT else 0
		"float":
			return float(v) if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT else 0.0
		"bool":
			return v if typeof(v) == TYPE_BOOL else false
	return null


## A request body: the contract's fields only, optional ones left out when unset (null, "" or []).
static func write(type_name: String, value: Dictionary) -> Dictionary:
	var fields: Dictionary = TYPES.get(type_name, {})
	var out := {}
	for name in fields:
		var required: bool = fields[name][1]
		var v: Variant = value.get(name)
		var unset: bool = v == null or (typeof(v) == TYPE_STRING and v == "") or (typeof(v) == TYPE_ARRAY and v.is_empty())
		if unset and not required:
			continue
		out[name] = _write_kind(fields[name][0], v)
	return out


static func _write_kind(kind: String, v: Variant) -> Variant:
	if kind.begins_with("[]"):
		var list := []
		if typeof(v) == TYPE_ARRAY:
			for x in v:
				list.append(_write_kind(kind.substr(2), x))
		return list
	if kind.begins_with("@"):
		return write(kind.substr(1), v if typeof(v) == TYPE_DICTIONARY else {})
	match kind:
		"string":
			return "" if v == null else str(v)
		"int":
			return int(v) if v != null else 0
		"float":
			return float(v) if v != null else 0.0
		"bool":
			return bool(v) if v != null else false
	return v
