shader_type canvas_item;

//fills the item with the dominant colour around a region of a texture (the
//traits background of SideIcons: the colour of the card's text box around
//it). Every pixel takes the same 24 samples, just outside the region: 16
//under it, and 4 on each side, on their lower part (from side_from). Not
//above: the traits line is at the top of the text box, above it is the
//card's art (a grey art made the background grey). Their mean is then pulled
//towards the colour most of them share (a few passes where the samples far
//from the current colour count less), so that a bit of art or text doesn't
//darken it. Cheap for a small item, nothing to compute on the CPU. Its edges
//can fade to transparent (fade)
//With text_mode, it colours text instead (the traits label, drawn over that
//background, with the same parameters): text_dark on a light background,
//text_light on a dark one

uniform sampler2D source;
//the region, in uv of source: x, y, width, height
uniform vec4 region = vec4(0.0, 0.0, 1.0, 1.0);
//distance between the region and the samples, in uv of source
uniform vec2 margin = vec2(0.0, 0.0);
//the side samples go from this height of the region (0: top, 1: bottom)
//down to its bottom
uniform float side_from = 0.5;
//colour distance under which a sample still counts (rgb, 0 to 1.7)
uniform float tolerance = 0.25;
//the edges fade to transparent over this distance (left/right, top/bottom),
//in uv of the item (0: no fade)
uniform vec2 fade = vec2(0.0, 0.0);
//text_mode: the item is text (glyph alpha from TEXTURE), coloured to stay
//readable on the background colour
uniform bool text_mode = false;
uniform vec4 text_dark : hint_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec4 text_light : hint_color = vec4(0.85, 0.85, 0.85, 1.0);
//background luminance (0 to 1) under which the text is text_light
uniform float light_text_under = 0.4;

//constant loop bounds (GLES2): 24 samples
vec2 ring_uv(int i) {
	vec2 p;
	if (i < 16) {
		p = vec2((float(i) + 0.5) / 16.0, 1.0);
	} else if (i < 20) {
		p = vec2(0.0, mix(side_from, 1.0, (float(i - 16) + 0.5) / 4.0));
	} else {
		p = vec2(1.0, mix(side_from, 1.0, (float(i - 20) + 0.5) / 4.0));
	}
	return region.xy - margin + (region.zw + 2.0 * margin) * p;
}

void fragment() {
	vec3 result = vec3(0.0);
	for (int i = 0; i < 24; i++) {
		result += texture(source, ring_uv(i)).rgb;
	}
	result /= 24.0;

	float tolerance_sq = max(0.0001, tolerance * tolerance);
	for (int iteration = 0; iteration < 3; iteration++) {
		vec3 sum = vec3(0.0);
		float weight_sum = 0.0;
		for (int i = 0; i < 24; i++) {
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
	if (text_mode) {
		float luminance = dot(result, vec3(0.299, 0.587, 0.114));
		vec4 text = mix(text_dark, text_light, step(luminance, light_text_under));
		COLOR = vec4(text.rgb, text.a * texture(TEXTURE, UV).a * COLOR.a);
	} else {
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
}
