// The round play button: gold while playing, a pale disc while paused.
shader_type canvas_item;

uniform vec4 middle = vec4(0.984, 0.741, 0.188, 1.0);
uniform vec4 second = vec4(0.933, 0.667, 0.118, 1.0);
uniform vec4 third = vec4(0.863, 0.588, 0.078, 1.0);
uniform vec4 last = vec4(0.796, 0.529, 0.059, 1.0);
uniform vec4 line = vec4(1.0, 0.839, 0.431, 0.85);
uniform float on = 1.0;
uniform float width = 46.6; // in pixels
uniform float unit = 1.0;

void fragment() {
	float d = (length(UV - 0.5) - 0.5) * width;
	// To the farthest corner, as a gradient with no size of its own is.
	float r = length(UV - vec2(0.5, 0.46)) / length(vec2(0.5, 0.54));
	vec4 c = r < 0.45 ? mix(middle, second, r / 0.45) : r < 0.82 ? mix(second, third, (r - 0.45) / 0.37) : mix(third, last, clamp((r - 0.82) / 0.18, 0.0, 1.0));
	c.rgb = mix(c.rgb, line.rgb, line.a * clamp(d + unit + 0.5, 0.0, 1.0));
	c = mix(vec4(1.0, 1.0, 1.0, 0.13), c, on);
	COLOR = vec4(c.rgb, c.a * clamp(0.5 - d, 0.0, 1.0) * COLOR.a);
}
