## The same on screen whatever the game's colour space. Godot's Forward+ and Mobile
## renderers blend in linear light when the viewport has HDR 2D on (use_hdr_2d); every colour in
## The design is what a person sees, as blending in gamma gives. In that case:
##  - a surface over the game or album art (the panel, the plain capsule, the wheel's layers and
##    dark layer, state A's pills, the art tint) is drawn in two passes, darken then add light,
##    fitted per colour channel to be as close as possible over every background;
##  - a layer on the player's own dark surfaces (text, icons, pills, buttons, rows, the rim) gets a
##    colour and opacity fitted over those surfaces;
##  - what lies straight over the game (the wheel's thumbs) is fitted over the game's whole range.
## Godot turns every colour it is given from sRGB into linear, so fitted linear values are handed
## over in their sRGB spelling.
extends RefCounted

## Set by the player from its viewport each frame.
static var linear := false

## The player's own dark surfaces, as Gamma shows them (the darkest and the lightest).
const ON_PLAYER_B1 := 0.11
const ON_PLAYER_B2 := 0.14
const ON_GAME_B1 := 0.125
const ON_GAME_B2 := 1.0
const SAMPLES := 33

static var _fit_cache := {}
static var _darken: CanvasItemMaterial
static var _light: CanvasItemMaterial
static var _premult: ShaderMaterial

## Layers on the player in linear light: colours come premultiplied; a texture's alpha (a glyph,
## an icon's edge) scales its light too.
const PREMULT_SHADER := """shader_type canvas_item;
render_mode blend_premul_alpha;
void fragment() {
	COLOR.rgb *= texture(TEXTURE, UV).a;
}
"""


static func premult_material() -> ShaderMaterial:
	if _premult == null:
		var sh := Shader.new()
		sh.code = PREMULT_SHADER
		_premult = ShaderMaterial.new()
		_premult.shader = sh
	return _premult


static func active_for(vp: Viewport) -> bool:
	if vp == null or not vp.use_hdr_2d:
		return false
	return RenderingServer.get_current_rendering_method() != "gl_compatibility"


static func darken_material() -> CanvasItemMaterial:
	if _darken == null:
		_darken = CanvasItemMaterial.new()
		_darken.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
	return _darken


static func light_material() -> CanvasItemMaterial:
	if _light == null:
		_light = CanvasItemMaterial.new()
		_light.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	return _light


static func to_linear(c: float) -> float:
	c = clampf(c, 0, 1)
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)


static func to_gamma(c: float) -> float:
	c = clampf(c, 0, 1)
	return c * 12.92 if c <= 0.0031308 else 1.055 * pow(c, 1 / 2.4) - 0.055


## A colour as drawn on the player's own surfaces (or straight over the game).
static func col(c: Color, on_game := false) -> Color:
	if not linear:
		return c
	return on_player(c, c.a, on_game)


## The arithmetic: the premultiplied colour and opacity that, blended in linear light, give what
## Gamma gives over the two ends of the backgrounds, in the sRGB spelling Godot expects. Where no
## opacity fits (a light layer on a dark surface), the opacity is 0 and the colour is light added.
static func on_player(gamma: Color, alpha: float, on_game := false) -> Color:
	alpha = clampf(alpha, 0, 1)
	var b1 := ON_GAME_B1 if on_game else ON_PLAYER_B1
	var b2 := ON_GAME_B2 if on_game else ON_PLAYER_B2
	var l1 := to_linear(b1)
	var l2 := to_linear(b2)
	var t1 := Vector3(to_linear(alpha * gamma.r + (1 - alpha) * b1), to_linear(alpha * gamma.g + (1 - alpha) * b1), to_linear(alpha * gamma.b + (1 - alpha) * b1))
	var t2 := Vector3(to_linear(alpha * gamma.r + (1 - alpha) * b2), to_linear(alpha * gamma.g + (1 - alpha) * b2), to_linear(alpha * gamma.b + (1 - alpha) * b2))
	var k := clampf(0.2126 * (t2.x - t1.x) / (l2 - l1) + 0.7152 * (t2.y - t1.y) / (l2 - l1) + 0.0722 * (t2.z - t1.z) / (l2 - l1), 0, 1)
	return Color(to_gamma(t1.x - k * l1), to_gamma(t1.y - k * l1), to_gamma(t1.z - k * l1), 1 - k)


## A surface's two passes: out = K·behind + P per channel, in linear light. Returns [K, P].
static func fit_surface(c: Color) -> Array:
	var key := c.to_rgba32()
	if _fit_cache.has(key):
		return _fit_cache[key]
	var k := Vector3()
	var p := Vector3()
	for ch in 3:
		var r := _fit_channel(c[ch], c.a)
		k[ch] = r[0]
		p[ch] = r[1]
	_fit_cache[key] = [k, p]
	return [k, p]


static func surface_error(s: float, a: float, k: float, p: float) -> float:
	var worst := 0.0
	for i in SAMPLES:
		var b := float(i) / (SAMPLES - 1)
		worst = maxf(worst, absf(to_gamma(p + k * to_linear(b)) - (a * s + (1 - a) * b)))
	return worst


static func _fit_channel(s: float, a: float) -> Array:
	if a >= 1:
		return [0.0, to_linear(s)]
	if a <= 0:
		return [1.0, 0.0]
	var lo := 0.0
	var hi := 1.0
	const G := 0.618034
	var k1 := hi - G * (hi - lo)
	var k2 := lo + G * (hi - lo)
	var e1: float = _error_for(s, a, k1)[0]
	var e2: float = _error_for(s, a, k2)[0]
	for i in 18:
		if e1 <= e2:
			hi = k2
			k2 = k1
			e2 = e1
			k1 = hi - G * (hi - lo)
			e1 = _error_for(s, a, k1)[0]
		else:
			lo = k1
			k1 = k2
			e1 = e2
			k2 = lo + G * (hi - lo)
			e2 = _error_for(s, a, k2)[0]
	var k := (lo + hi) / 2
	return [k, _error_for(s, a, k)[1]]


## [the worst error, P] for a darkening K: P balances the largest error above against the largest below.
static func _error_for(s: float, a: float, k: float) -> Array:
	var lo := 0.0
	var hi := 1.0
	var p := 0.0
	for i in 18:
		p = (lo + hi) / 2
		var over := -INF
		var under := INF
		for j in SAMPLES:
			var b := float(j) / (SAMPLES - 1)
			var e := to_gamma(p + k * to_linear(b)) - (a * s + (1 - a) * b)
			over = maxf(over, e)
			under = minf(under, e)
		if over + under > 0:
			hi = p
		else:
			lo = p
	p = (lo + hi) / 2
	return [surface_error(s, a, k, p), p]


## Two surfaces drawn one over the other (the art tint, then the overlay) fitted as one: the
## upper one's passes, given the lower one's. Returns [K, P] for the upper one.
static func fit_as_one(lower: Color, upper: Color) -> Array:
	var a := 1 - (1 - upper.a) * (1 - lower.a)
	var combined := Color(0, 0, 0, 0)
	if a > 0:
		combined = Color((upper.a * upper.r + (1 - upper.a) * lower.a * lower.r) / a,
			(upper.a * upper.g + (1 - upper.a) * lower.a * lower.g) / a,
			(upper.a * upper.b + (1 - upper.a) * lower.a * lower.b) / a, a)
	var low := fit_surface(lower)
	var both := fit_surface(combined)
	var k := Vector3()
	var p := Vector3()
	for ch in 3:
		# Both passes of the upper one over the lower one's: K = Ku·Kl, P = Ku·Pl + Pu.
		var ku: float = clampf(both[0][ch] / low[0][ch], 0, 1) if low[0][ch] > 1e-4 else 1.0
		k[ch] = ku
		p[ch] = maxf(0, both[1][ch] - ku * low[1][ch])
	return [k, p]
