## The player's colours, fonts, icons and text helpers.
extends RefCounted

const WHITE := Color(1, 1, 1)
const TEXT_80 := Color(1, 1, 1, 0.8)
## The faintest white any text is drawn at, for contrast.
const TEXT_50 := Color(1, 1, 1, 0.5)
const TRACK_REST := Color(1, 1, 1, 0.301961)
const DIVIDER := Color(1, 1, 1, 0.25)
const PILL_50 := Color(0x2C / 255.0, 0x2C / 255.0, 0x2E / 255.0, 0.5)
const BUTTON_50 := Color(0x73 / 255.0, 0x73 / 255.0, 0x73 / 255.0, 0.5)
const ROW_ACTIVE := Color(0x56 / 255.0, 0x56 / 255.0, 0x56 / 255.0, 0.3)
const ACCENT_GOLD := Color(0xF6 / 255.0, 0xB1 / 255.0, 0x39 / 255.0)
const RING_GOLD_19 := Color(0xFF / 255.0, 0xB9 / 255.0, 0x0F / 255.0, 0.19)
const ART_TINT := Color(0x17 / 255.0, 0x17 / 255.0, 0x17 / 255.0, 0.5)
const SECONDARY := Color(0x8E / 255.0, 0x8E / 255.0, 0x93 / 255.0)
const SCRIM := Color(0, 0, 0, 0.3)

const PATH_CAPSULE_PLAIN := "M0 9C0 4.02944 4.02944 0 9 0H523C527.971 0 532 4.02944 532 9V130.621C532 132.717 531.269 134.747 529.932 136.361L517.199 151.74C515.49 153.805 512.948 155 510.267 155H9C4.02944 155 0 150.971 0 146V9Z"
const PATH_CAPSULE_ART := "M0 18C0 9.51472 0 5.27208 2.63604 2.63604C5.27208 0 9.51472 0 18 0H514C522.485 0 526.728 0 529.364 2.63604C532 5.27208 532 9.51472 532 18V127.379C532 130.588 532 132.193 531.467 133.672C530.935 135.15 529.911 136.386 527.865 138.858L519.899 148.479C517.244 151.685 515.917 153.288 514.097 154.144C512.278 155 510.197 155 506.034 155H18C9.51472 155 5.27208 155 2.63604 152.364C0 149.728 0 145.485 0 137V18Z"
const PATH_WHEEL_BG := "M11.2873 7.01842C13.9405 3.57256 15.2672 1.84964 17.1465 0.924819C19.0258 0 21.2003 0 25.5493 0H320C328.485 0 332.728 0 335.364 2.63604C338 5.27208 338 9.51472 338 18V252.196C338 255.231 338 256.749 337.52 258.159C337.04 259.569 336.114 260.772 334.262 263.177L326.713 272.982C324.059 276.427 322.733 278.15 320.854 279.075C318.974 280 316.8 280 312.451 280H18C9.51472 280 5.27208 280 2.63604 277.364C0 274.728 0 270.485 0 262V27.8044C0 24.7689 0 23.2511 0.480052 21.8408C0.960103 20.4305 1.88607 19.2279 3.73799 16.8228L11.2873 7.01842Z"
const PATH_WHEEL_OVERLAY := "M13.9893 3.50921C15.6931 1.29645 18.3276 0 21.1203 0H329C333.971 0 338 4.02944 338 9V255.259C338 257.245 337.343 259.176 336.131 260.75L324.011 276.491C322.307 278.704 319.672 280 316.88 280H8.99999C4.02943 280 0 275.971 0 271V24.7409C0 22.7545 0.657139 20.824 1.869 19.2501L13.9893 3.50921Z"

## Every word the player writes itself, in one table.
const WORDS := {
	"stations": "Stations", "playlist": "Playlist", "djs": "DJs",
	"shuffle": "Shuffle", "add_to_queue": "Add to Queue", "share": "Share",
	"powered_by": "Powered by ", "shop_now": "Shop now", "ads": "Ads",
	# An ad whose advertiser is empty is named this.
	"ad": "Ad",
	"song_artist_gap": " - ", "time_gap": " - ", "link_copied": "Link copied",
	"test_prefix": "TEST · ", "default_brand": "Synxed",
	"one_track": "1 track", "tracks": " tracks", "ellipsis": "...",
	# Link to Synxed Hub.
	"link_hub": "Link to Synxed Hub",
	"link_hub_sub": "Enter this code in the Synxed Hub app or at the address below. It works once, for 10 minutes.",
	"time_left": " left", "code_copied": "Code copied", "new_code": "New code", "try_again": "Try again",
	"link_failed": "Couldn't get a code. Try again.", "already_linked": "Already linked? You can unlink in the Hub.",
	# The game never learns whether its code was used, so the time's line also says how to finish.
	"link_close_gap": " · ", "link_close": "Entered it in the Hub? You can close this.",
	"code_run_out": "This code has run out",
	# On a phone or tablet the code's link opens the Hub app; the code is for another device.
	"link_hub_sub_phone": "Opening the Synxed Hub app. It works once, for 10 minutes.",
	"open_hub": "Open Synxed Hub", "other_device": "On another device? Enter this code:",
	# Once linked: the row, and its screen (no code is asked for).
	"linked_hub": "Linked to Synxed Hub",
	"linked_hub_sub": "This game's listening goes to your Synxed Hub account. You can see it, or unlink, in the Hub.",
	"linked_hub_last": "Open the Synxed Hub app or hub.synxed.com to see it.",
	# About this ad: why this ad, and reporting it. An ad that came with no facts is named by its source.
	"about_ad": "About this ad", "close": "Close", "why_this_ad": "Why you're hearing this ad",
	"ad_comes_from": "This ad comes from %s.", "report_ad": "Report this ad",
	"reason_offensive": "It's offensive", "reason_not_for_my_age": "It's not right for my age",
	"reason_misleading_or_scam": "It's misleading or a scam", "reason_too_loud": "It's too loud",
	"reason_something_else": "Something else",
	"send_report": "Send report", "sending": "Sending…", "report_thanks": "Thanks. We'll look into this ad.",
	"report_offline": "We couldn't send your report. Check your connection and try again.",
	"report_too_many": "You've sent several reports. Try again in a little while.",
	"report_refused": "We couldn't send your report. Please try again.",
}

enum Weight { REGULAR, MEDIUM, BOLD }

const FONTS := [
	preload("../fonts/Onest-Regular.ttf"),
	preload("../fonts/Onest-Medium.ttf"),
	preload("../fonts/Onest-Bold.ttf"),
]

## The letters Onest doesn't have, in the same weight: Arabic and Hebrew song names read the same on every platform,
## whatever fonts the system has. Used only for a text with such letters (font_for), so every other text is drawn
## from Onest exactly as before.
const FALLBACKS := [
	[preload("../fonts/NotoSansArabic-Regular.ttf"), preload("../fonts/NotoSansHebrew-Regular.ttf")],
	[preload("../fonts/NotoSansArabic-Medium.ttf"), preload("../fonts/NotoSansHebrew-Medium.ttf")],
	[preload("../fonts/NotoSansArabic-Bold.ttf"), preload("../fonts/NotoSansHebrew-Bold.ttf")],
]
## Onest with fallbacks, per kind of text (font_for), each an array by weight; made on first use.
static var _variations := {}

const ICONS := {
	"icon-pause": preload("../assets/icon-pause.png"),
	"icon-play": preload("../assets/icon-play.png"),
	"icon-skip-forward": preload("../assets/icon-skip-forward.png"),
	"icon-heart-outline": preload("../assets/icon-heart-outline.png"),
	"icon-heart-filled": preload("../assets/icon-heart-filled.png"),
	"icon-menu": preload("../assets/icon-menu.png"),
	"icon-close": preload("../assets/icon-close.png"),
	"icon-shuffle": preload("../assets/icon-shuffle.png"),
	"icon-list-plus": preload("../assets/icon-list-plus.png"),
	"icon-share-2": preload("../assets/icon-share-2.png"),
	"icon-link": preload("../assets/icon-link.png"),
	"icon-check": preload("../assets/icon-check.png"),
	"icon-info": preload("../assets/icon-info.png"),
	"wheel-icon-pause-circle": preload("../assets/wheel-icon-pause-circle.png"),
	"wheel-icon-heart": preload("../assets/wheel-icon-heart.png"),
	"wheel-icon-skip": preload("../assets/wheel-icon-skip.png"),
	"progress-track-music-wave": preload("../assets/progress-track-music-wave.png"),
	"progress-track-ad-wave": preload("../assets/progress-track-ad-wave.png"),
	"wheel-progress-track-wave": preload("../assets/wheel-progress-track-wave.png"),
}

## Our mascot, when the look has no avatar.
const MASCOT := preload("../assets/mascot-avatar-256.png")


static func font(w: int) -> Font:
	return FONTS[w]


## What a text needs beyond Onest, from one look at its letters: PLAIN (nothing), RTL (Arabic or Hebrew letters), CJK_SC
## (Chinese or Korean letters: Han, Hangul, full-width forms) or CJK_JA (those with a kana letter, so Japanese). Han
## letters take the font of their language's forms: a kana letter marks a title as Japanese, and so does the game's locale (`ja`) for one
## without kana, whose letters alone can't say which language it is.
enum Needs { PLAIN, RTL, CJK_SC, CJK_JA }


static func needs(text: String) -> int:
	var rtl := false
	var cjk := false
	for i in text.length():
		var c := text.unicode_at(i)
		if _is_kana_letter(c):
			return Needs.CJK_JA
		if (c >= 0x0590 and c <= 0x08FF) or (c >= 0xFB1D and c <= 0xFDFF) or (c >= 0xFE70 and c <= 0xFEFC):
			rtl = true
		elif (c >= 0x1100 and c <= 0x11FF) or (c >= 0x2E80 and c <= 0x9FFF) or (c >= 0xA960 and c <= 0xA97F) \
				or (c >= 0xAC00 and c <= 0xD7FF) or (c >= 0xF900 and c <= 0xFAFF) or (c >= 0xFF00 and c <= 0xFFEF):
			cjk = true
	if cjk:
		return Needs.CJK_JA if _japanese_game() else Needs.CJK_SC
	return Needs.RTL if rtl else Needs.PLAIN


## Whether a character is a kana letter (hiragana, katakana, small and half-width katakana). The marks and punctuation
## in those blocks don't count: the middle dot (・) and the long-vowel mark (ー) appear in Chinese too.
static func _is_kana_letter(c: int) -> bool:
	return (c >= 0x3041 and c <= 0x3096) or (c >= 0x309D and c <= 0x309F) \
			or (c >= 0x30A1 and c <= 0x30FA) or (c >= 0x30FD and c <= 0x30FF) \
			or (c >= 0x31F0 and c <= 0x31FF) \
			or (c >= 0xFF66 and c <= 0xFF6F) or (c >= 0xFF71 and c <= 0xFF9D)


## Whether the game's locale is Japanese (`ja`, `ja_JP`, `ja-JP`).
static func _japanese_game() -> bool:
	var loc := TranslationServer.get_locale().to_lower()
	return loc == "ja" or loc.begins_with("ja_") or loc.begins_with("ja-")


## Whether a text has letters of a right-to-left script (Arabic, Hebrew).
static func has_rtl_letters(text: String) -> bool:
	return needs(text) == Needs.RTL


## The public names of each platform's Chinese and Japanese fonts, the first one found being used. Godot's own system
## fallback may be given a font it can't load for Han characters (macOS names PingFang, inside a private framework, which
## loads by no name either), so the add-on asks for these by name. Korean (Hangul) comes from the system fallback after
## them, which finds it everywhere.
const CJK_NAMES_SC := ["Hiragino Sans GB", "Microsoft YaHei", "Noto Sans CJK SC", "Noto Sans SC", "Droid Sans Fallback"]
const CJK_NAMES_JA := ["Hiragino Sans", "Yu Gothic", "Noto Sans CJK JP", "Noto Sans JP", "Droid Sans Fallback"]
const _WEIGHTS := [400, 500, 700]


## The font a text is drawn and measured in: Onest, and for a text with letters it doesn't have, Onest with fonts after it
## in the same weight: the Noto Arabic and Hebrew faces for right-to-left text; for Chinese or Korean, the system's Chinese
## font; for Japanese, its Japanese font (each asked for by name, after the Noto faces). Any other text is plain Onest, so
## it is drawn exactly as before; a right-to-left title never loads a CJK font.
## tabular: Onest's tabular figures (its `tnum` feature), for the times that tick, so a time line keeps its width as its
## digits change. Those lines hold digits and English words only, so it applies to plain text.
static func font_for(w: int, text: String, tabular := false) -> Font:
	var kind := needs(text)
	if kind == Needs.PLAIN:
		return _tabular_font(w) if tabular else FONTS[w]
	if _variations.is_empty():
		for k in [Needs.RTL, Needs.CJK_SC, Needs.CJK_JA]:
			var per: Array = []
			for i in FONTS.size():
				var v := FontVariation.new()
				v.base_font = FONTS[i]
				var faces: Array[Font] = []
				faces.assign(FALLBACKS[i])
				if k != Needs.RTL:
					var cjk := SystemFont.new()
					cjk.font_names = PackedStringArray(CJK_NAMES_JA if k == Needs.CJK_JA else CJK_NAMES_SC)
					cjk.font_weight = _WEIGHTS[i]
					faces.append(cjk)
				v.fallbacks = faces
				per.append(v)
			_variations[k] = per
	return _variations[kind][w]


## Onest in a weight with its tabular figures on, made on first use.
static var _tabular := {}


static func _tabular_font(w: int) -> Font:
	if not _tabular.has(w):
		var v := FontVariation.new()
		v.base_font = FONTS[w]
		v.opentype_features = {TextServerManager.get_primary_interface().name_to_tag("tnum"): 1}
		_tabular[w] = v
	return _tabular[w]


static func hex(s: String, alpha := 1.0) -> Color:
	var c := Color.html(s)
	c.a = alpha
	return c


## A colour from the server: "#rrggbb" only.
static func parse_hex(s: Variant) -> Variant:
	if typeof(s) != TYPE_STRING or s.length() != 7 or s[0] != "#" or not s.substr(1).is_valid_hex_number():
		return null
	return Color.html(s)


## Text from the server, made safe to draw: no control characters, at most 200 characters.
## Spaces that draw nothing, beyond what strip_edges takes: no-break, ideographic and zero-width ones.
const _NOTHING_SPACES := [0x00A0, 0x2007, 0x202F, 0x3000, 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF]


## Whether [value] would draw nothing once cleaned (empty, spaces, control characters or zero-width spaces).
static func blank(value: Variant) -> bool:
	var s := clean(value).strip_edges()
	for i in s.length():
		if not _NOTHING_SPACES.has(s.unicode_at(i)) and s.unicode_at(i) > 32:
			return false
	return true


static func clean(value: Variant) -> String:
	if typeof(value) != TYPE_STRING:
		return ""
	var s: String = value.substr(0, 200)
	var out := ""
	for i in s.length():
		var c := s.unicode_at(i)
		out += " " if c < 32 or c == 127 else s[i]
	return out


## Text cut to fit, ending in "..." straight after the last letter.
static func fit(text: String, f: Font, size: int, max_width: float) -> String:
	text = clean(text)
	if width(text, f, size) <= max_width + 0.01 or text.is_empty():
		return text
	var lo := 0
	var hi := text.length()
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if width(cut(text, mid), f, size) <= max_width:
			lo = mid
		else:
			hi = mid - 1
	return cut(text, lo)


## A brand label too long for its room keeps its end, so the game's name is always
## whole: the longest end of the text that fits, after "...", with no space after the dots
## ("...× GAME NAME").
static func fit_end(text: String, f: Font, size: int, max_width: float) -> String:
	text = clean(text)
	if width(text, f, size) <= max_width + 0.01 or text.is_empty():
		return text
	var lo := 0
	var hi := text.length()
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if width(cut_start(text, mid), f, size) <= max_width:
			lo = mid
		else:
			hi = mid - 1
	return cut_start(text, lo)


## A test key's label keeps its mark "TEST · " whole, and its end; the dots go right
## after the mark ("TEST · ...× GAME NAME").
static func fit_end_marked(text: String, mark: String, f: Font, size: int, max_width: float) -> String:
	text = clean(text)
	if mark.is_empty() or not text.begins_with(mark) or width(text, f, size) <= max_width + 0.01:
		return fit_end(text, f, size, max_width)
	var rest := text.substr(mark.length())
	var room := max_width - width(mark, f, size)
	if room <= width(WORDS.ellipsis, f, size):
		return mark + WORDS.ellipsis
	return mark + fit_end(rest, f, size, room)


## Words wrapped to lines no wider than max_width (state G's subtitle).
static func wrap(text: String, f: Font, size: int, max_width: float) -> PackedStringArray:
	var lines := PackedStringArray()
	var line := ""
	for word in clean(text).split(" ", false):
		var next := word if line.is_empty() else line + " " + word
		if not line.is_empty() and width(next, f, size) > max_width:
			lines.append(line)
			line = word
		else:
			line = next
	if not line.is_empty():
		lines.append(line)
	return lines


static func cut_start(text: String, length: int) -> String:
	return WORDS.ellipsis + text.substr(text.length() - mini(length, text.length())).strip_edges(true, false)


static func cut(text: String, length: int) -> String:
	var end := mini(length, text.length())
	while end > 0:
		var ch := text[end - 1]
		if ch == " " or ch == "\t" or ".,;:!?-–—·•'\"()[]/\\|&*+=_~".contains(ch):
			end -= 1
		else:
			break
	return text.substr(0, end) + WORDS.ellipsis


## Measured at 4× and scaled back: at small sizes the font's advances are whole pixels, which
## adds up to points over a line.
static func width(text: String, f: Font, size: int) -> float:
	return f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size * 4).x / 4.0


## "capitalize" as the design draws it: the first letter of each word upper case.
static func capitalize(value: String) -> String:
	var out := ""
	var start := true
	for i in value.length():
		var ch := value[i]
		if ch == " " or ch == "-":
			start = true
			out += ch
			continue
		out += ch.to_upper() if start else ch
		start = false
	return out


static func time(seconds: float) -> String:
	var s := maxi(0, int(seconds))
	return "%d:%02d" % [s / 60, s % 60]
