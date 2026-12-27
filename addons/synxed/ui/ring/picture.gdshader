// A picture cut to a rounded box or a circle, with a line just inside its edge.
shader_type canvas_item;

uniform sampler2D picture : filter_linear_mipmap, repeat_disable;
uniform bool has_picture = false;
uniform vec2 box = vec2(100.0);
uniform float corner = 6.0;
uniform float line = 0.0;
uniform float inset = 0.0;
// Where the picture lies in the box, as parts of it: its corner and its size.
uniform vec4 place = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec4 empty = vec4(1.0, 1.0, 1.0, 0.06);

float edge(vec2 p, vec2 half_size, float r) {
	vec2 q = abs(p) - half_size + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 p = (UV - 0.5) * box;
	float d = edge(p, box * 0.5, corner);
	vec4 c = empty;
	if (has_picture) {
		vec2 at = (UV - place.xy) / place.zw;
		vec4 t = texture(picture, at);
		float within = step(0.0, at.x) * step(at.x, 1.0) * step(0.0, at.y) * step(at.y, 1.0);
		c = vec4(t.rgb, t.a * within * clamp(0.5 - d - inset, 0.0, 1.0));
	}
	float l = line > 0.0 ? 0.18 * clamp(d + line + 0.5, 0.0, 1.0) : 0.0;
	float a = l + c.a * (1.0 - l);
	vec3 rgb = (vec3(l) + c.rgb * c.a * (1.0 - l)) / max(a, 0.0001);
	COLOR = vec4(rgb, a * clamp(0.5 - d, 0.0, 1.0) * COLOR.a);
}
