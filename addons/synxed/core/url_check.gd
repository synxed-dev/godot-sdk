## Addresses from the server are checked before use: an image, audio or link address must be
## plain https with a host name on the internet, no user name or password, and no spaces or
## control characters. Nothing from the server is ever put into the player as markup.
extends RefCounted

const MAX_LENGTH := 2048


static func is_plain_https(url: Variant) -> bool:
	if typeof(url) != TYPE_STRING:
		return false
	var s: String = url
	if s.is_empty() or s.length() > MAX_LENGTH or not s.begins_with("https://"):
		return false
	for i in s.length():
		var c := s.unicode_at(i)
		if c <= 32 or c >= 127 or c == 92 or c == 34 or c == 60 or c == 62:
			return false
	var rest := s.substr(8)
	var end := rest.length()
	for sep in ["/", "?", "#"]:
		var at := rest.find(sep)
		if at >= 0 and at < end:
			end = at
	var authority := rest.substr(0, end)
	if authority.is_empty() or authority.contains("@"):
		return false
	var host := authority
	if host.begins_with("["):
		return false # an IP address
	var colon := host.rfind(":")
	if colon >= 0:
		var port := host.substr(colon + 1)
		if port.is_empty() or not port.is_valid_int() or int(port) < 1 or int(port) > 65535:
			return false
		host = host.substr(0, colon)
	host = host.to_lower()
	if host.is_empty() or host.ends_with(".") or not host.contains("."):
		return false
	if host == "localhost" or host.ends_with(".localhost") or host.ends_with(".local") or host.ends_with(".internal"):
		return false
	# A name, not an IP address.
	if host.is_valid_ip_address():
		return false
	var labels := host.split(".")
	if labels[labels.size() - 1].is_valid_int():
		return false
	for label in labels:
		if label.is_empty() or label.length() > 63 or label.begins_with("-") or label.ends_with("-"):
			return false
		for i in label.length():
			var ch := label.unicode_at(i)
			var ok := (ch >= 97 and ch <= 122) or (ch >= 48 and ch <= 57) or ch == 45
			if not ok:
				return false
	return true
