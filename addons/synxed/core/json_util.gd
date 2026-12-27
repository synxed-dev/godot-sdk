## JSON that never logs into the game's output: an empty or damaged text reads as null.
extends RefCounted


static func parse(text: String) -> Variant:
	if text.is_empty():
		return null
	var j := JSON.new()
	if j.parse(text) != OK:
		return null
	return j.data
