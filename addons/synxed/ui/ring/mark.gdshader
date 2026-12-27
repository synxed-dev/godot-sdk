// A station's mark: its shape in white, whatever its file's own colour.
shader_type canvas_item;

void fragment() {
	COLOR = vec4(vec3(1.0), texture(TEXTURE, UV).a * COLOR.a);
}
