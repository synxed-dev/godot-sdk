## The radio service the add-on talks to, in every build. No project setting chooses another.
extends RefCounted

const RADIO_URL := "https://radio.synxed.com"
## The Synxed Hub's host: a link code's link opens only on it.
const HUB_HOST := "hub.synxed.com"


## The radio every build talks to.
static func radio_url() -> String:
	return RADIO_URL


## A link opens only when it is https on the Hub's host, with no user, password or port.
static func is_hub_link(link: String) -> bool:
	if not link.begins_with("https://"):
		return false
	var rest := link.substr(8)
	var end := rest.length()
	for sep in ["/", "?", "#"]:
		var i := rest.find(sep)
		if i != -1 and i < end:
			end = i
	var authority := rest.substr(0, end)
	if authority.contains("@") or authority.contains(":") or authority.is_empty():
		return false
	return authority.to_lower() == HUB_HOST
