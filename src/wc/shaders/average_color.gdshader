shader_type canvas_item;

//fills the item with the dominant colour around a region of a texture (the
//traits background of SideIcons: the colour of the card picture around it).
//Every pixel takes the same 32 samples, on a ring just outside the region:
//12 on the top side, 12 on the bottom, 4 on the left and right. Their mean is
//then pulled towards the colour most of them share (a few passes where the
//samples far from the current colour count less), so that a bit of picture
//or text on the ring doesn't darken it. Cheap for a small item, nothing to
//compute on the CPU. Its edges can fade to transparent (fade)

uniform sampler2D source;
//the region, in uv of source: x, y, width, height
uniform vec4 region = vec4(0.0, 0.0, 1.0, 1.0);
//distance between the region and the ring, in uv of source
uniform vec2 margin = vec2(0.0, 0.0);
//colour distance under which a sample still counts (rgb, 0 to 1.7)
uniform float tolerance = 0.25;
//the edges fade to transparent over this distance (left/right, top/bottom),
//in uv of the item (0: no fade)
uniform vec2 fade = vec2(0.0, 0.0);

//constant loop bounds (GLES2): 32 samples
vec2 ring_uv(int i) {
	vec2 p;
	if (i < 12) {
		p = vec2((float(i) + 0.5) / 12.0, 0.0);
	} else if (i < 24) {
		p = vec2((float(i - 12) + 0.5) / 12.0, 1.0);
	} else if (i < 28) {
		p = vec2(0.0, (float(i - 24) + 0.5) / 4.0);
	} else {
		p = vec2(1.0, (float(i - 28) + 0.5) / 4.0);
	}
	return region.xy - margin + (region.zw + 2.0 * margin) * p;
}

void fragment() {
	vec3 result = vec3(0.0);
	for (int i = 0; i < 32; i++) {
		result += texture(source, ring_uv(i)).rgb;
	}
	result /= 32.0;

	float tolerance_sq = max(0.0001, tolerance * tolerance);
	for (int iteration = 0; iteration < 3; iteration++) {
		vec3 sum = vec3(0.0);
		float weight_sum = 0.0;
		for (int i = 0; i < 32; i++) {
			vec3 c = texture(source, ring_uv(i)).rgb;
			vec3 d = c - result;
			float w = exp(-dot(d, d) / tolerance_sq);
			sum += c * w;
			weight_sum += w;
		}
		if (weight_sum > 0.0001) {
			result = sum / weight_sum;
		}
	}
	float alpha = 1.0;
	if (fade.x > 0.0) {
		alpha *= smoothstep(0.0, fade.x, UV.x) * smoothstep(0.0, fade.x, 1.0 - UV.x);
	}
	if (fade.y > 0.0) {
		alpha *= smoothstep(0.0, fade.y, UV.y) * smoothstep(0.0, fade.y, 1.0 - UV.y);
	}
	//modulate (and the ColorRect's own colour, white) still apply
	COLOR = vec4(result, alpha) * COLOR;
}
