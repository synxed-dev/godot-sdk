// The lit spot's gold band and its glow, from their colours by distance.
shader_type canvas_item;

uniform sampler2D by_distance : filter_linear, repeat_disable;

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	vec4 c = texture(by_distance, vec2(min(r, 1.0), 0.5));
	COLOR = vec4(c.rgb, c.a * step(r, 1.0) * COLOR.a);
}
