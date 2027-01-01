shader_type canvas_item;
// Black and white, darker (brightness): a preview that isn't the focus. For
// a whole branch of nodes, its children need use_parent_material

uniform float brightness : hint_range(0.0, 1.0) = 0.6;

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	float l = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	COLOR = vec4(vec3(l * brightness), c.a);
}
