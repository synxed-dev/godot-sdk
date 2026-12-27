// The card's dark glass: its shadow, its fill from top to bottom and the light line round its edge.
shader_type canvas_item;

uniform vec2 box = vec2(600.0, 400.0); // this rectangle, in pixels
uniform vec4 card = vec4(100.0, 80.0, 421.0, 242.0);
uniform float corner = 32.0;
uniform float corner_first = 32.0; // the top left one
uniform float unit = 1.0; // pixels to one of the frame's points

float edge(vec2 p, vec2 half_size, float r) {
	vec2 q = abs(p) - half_size + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 soft(vec2 x) {
	// The error function, near enough.
	vec2 s = sign(x);
	x = abs(x);
	vec2 t = 1.0 + (0.278393 + (0.230389 + 0.078108 * x * x) * x) * x;
	t *= t;
	return s - s / (t * t);
}

vec4 stops(float y, vec4 a, vec4 b, vec4 c, vec4 d, float at_b, float at_c) {
	if (y < at_b) return mix(a, b, y / at_b);
	if (y < at_c) return mix(b, c, (y - at_b) / (at_c - at_b));
	return mix(c, d, (y - at_c) / (1.0 - at_c));
}

void fragment() {
	vec2 half_size = card.zw * 0.5;
	vec2 p = UV * box - card.xy - half_size;
	float r = (p.x < 0.0 && p.y < 0.0) ? corner_first : corner;
	float d = edge(p, half_size, r);
	float inside = clamp(0.5 - d, 0.0, 1.0);
	float y = clamp(p.y / card.w + 0.5, 0.0, 1.0);
	vec4 fill = stops(y, vec4(vec3(74.0, 74.0, 76.0) / 255.0, 0.5), vec4(vec3(34.0, 34.0, 35.0) / 255.0, 0.56),
		vec4(vec3(28.0) / 255.0, 0.58), vec4(vec3(48.0, 47.0, 45.0) / 255.0, 0.56), 0.34, 0.7);
	float rim = stops(y, vec4(0.4), vec4(0.22), vec4(0.14), vec4(0.18), 0.38, 0.72).x;
	rim *= clamp(d + max(1.0, 1.2 * unit) + 0.5, 0.0, 1.0);
	float a = rim + fill.a * (1.0 - rim);
	vec3 glass = (vec3(rim) + fill.rgb * fill.a * (1.0 - rim)) / max(a, 0.001);
	float sigma = 25.0 * unit * 1.41421;
	vec2 q = p - vec2(0.0, 18.0 * unit);
	vec2 e = 0.5 * (soft((q + half_size) / sigma) - soft((q - half_size) / sigma));
	float shadow = 0.35 * e.x * e.y * (1.0 - inside);
	float all = a * inside + shadow;
	COLOR = vec4(glass * a * inside / max(all, 0.0001), all * COLOR.a);
}
