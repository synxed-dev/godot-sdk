// The game behind the ring, blurred and darkened, with the ring's own picture laid over it. The picture is drawn apart,
// blended in gamma, and is put over the game here in gamma too, so it looks the same in every renderer.
shader_type canvas_item;

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D ring : filter_linear, repeat_disable;
uniform vec2 ring_scale = vec2(1.0);
uniform vec4 veil = vec4(0.0235, 0.0235, 0.0275, 0.5);
// Blur radii in screen pixels: behind everything, and behind the card, whose own glass blurs again.
uniform float blur = 9.0;
uniform float card_blur = 16.6;
// The card's box in screen pixels from this rectangle's corner, and how round it is; no width: no card.
uniform vec4 card = vec4(0.0);
uniform float card_round = 32.0;
uniform vec2 pixels = vec2(1280.0, 720.0);
uniform float amount = 1.0;
uniform bool linear_light = false;

vec3 to_srgb(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

vec3 to_linear(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

void fragment() {
	float s = blur;
	if (card.z > 0.0) {
		vec2 q = abs(UV * pixels - card.xy - card.zw * 0.5) - card.zw * 0.5 + card_round;
		float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - card_round;
		s = mix(card_blur, blur, clamp(d + 0.5, 0.0, 1.0));
	}
	s *= amount;
	// A few taps of a smaller picture of the screen: as smooth as many of the whole one, at a fraction of the cost.
	float lod = max(0.0, log2(max(s, 0.001)) - 0.6);
	vec3 acc = vec3(0.0);
	float total = 0.0;
	for (int i = 0; i < 4; i++) {
		for (int j = 0; j < 4; j++) {
			vec2 o = vec2(float(i), float(j)) - 1.5;
			float w = exp(-dot(o, o) * 0.5);
			vec3 c = textureLod(screen, SCREEN_UV + o * s * 0.9 * SCREEN_PIXEL_SIZE, lod).rgb;
			acc += (linear_light ? to_srgb(c) : c) * w;
			total += w;
		}
	}
	vec3 c = mix(acc / total, veil.rgb, veil.a * amount);
	vec4 r = texture(ring, UV * ring_scale) * amount;
	c = r.rgb + c * (1.0 - r.a);
	COLOR = vec4(linear_light ? to_linear(c) : c, 1.0);
}
