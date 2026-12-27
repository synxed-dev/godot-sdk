// The glass over the game. What is behind is blurred by the recipe's frost (a Gaussian of
// the given radius in screen pixels), then the surface's colour is laid over it at its opacity,
// in gamma as the design blends. In a game blending in linear light the screen is read and
// written in linear values, and the blend is done in gamma between, so it is exact.
shader_type canvas_item;

// Read at whole-pixel offsets from the pixel's centre, at full size only: nearest filtering gives the same
// texels, and asks for no mipmaps, which the engine would otherwise rebuild for the whole screen every frame.
uniform sampler2D screen : hint_screen_texture, filter_nearest;
// Plain numbers, not a colour: Godot would turn a colour linear in an HDR viewport.
uniform vec3 fill_rgb = vec3(0.0588);
uniform float fill_alpha = 0.6;
uniform float radius = 2.0;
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
	vec3 acc = vec3(0.0);
	float total = 0.0;
	float s = max(radius, 0.001);
	for (int i = -4; i <= 4; i++) {
		for (int j = -4; j <= 4; j++) {
			// Whole pixels, so no filtering mixes texels (it would mix them in different spaces).
			vec2 o = round(vec2(float(i), float(j)) * (s / 2.0));
			float w = exp(-dot(o, o) / (2.0 * s * s));
			vec3 c = textureLod(screen, SCREEN_UV + o * SCREEN_PIXEL_SIZE, 0.0).rgb;
			acc += (linear_light ? to_srgb(c) : c) * w;
			total += w;
		}
	}
	vec3 behind = acc / total;
	vec3 out_c = mix(behind, fill_rgb, fill_alpha);
	COLOR = vec4(linear_light ? to_linear(out_c) : out_c, COLOR.a);
}
