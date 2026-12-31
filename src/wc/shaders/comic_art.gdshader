shader_type canvas_item;
// Card art in a comic panel frame (TextureRect): cut to a slanted
// parallelogram (top edge shifted right by slant, fraction of the width) with
// an ink border (fraction of the width).

uniform float slant : hint_range(0.0, 0.5) = 0.1;
uniform float border : hint_range(0.0, 0.1) = 0.025;
uniform vec4 ink_color : hint_color = vec4(0.02, 0.02, 0.03, 1.0);

void fragment() {
	float shift = slant * (1.0 - UV.y);
	float left = shift;
	float right = 1.0 - slant + shift;
	if (UV.x < left || UV.x > right) {
		discard;
	}
	vec4 tex = texture(TEXTURE, UV);
	vec3 col = tex.rgb;
	float aspect = TEXTURE_PIXEL_SIZE.y / TEXTURE_PIXEL_SIZE.x;
	float to_side = min(UV.x - left, right - UV.x);
	float to_tb = min(UV.y, 1.0 - UV.y) / aspect;
	if (min(to_side, to_tb) < border) {
		col = ink_color.rgb;
	}
	COLOR = vec4(col, tex.a * COLOR.a);
}
