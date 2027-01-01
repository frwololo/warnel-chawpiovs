shader_type canvas_item;
// Menu text buttons' backgrounds (balloons, starburst): halftone dots on
// the image's light parts (not its outline), growing from "from" to "to"
// (UV), in dot_color, fading to hover_color when hovered (hover 0 to 1).

uniform vec4 dot_color : hint_color = vec4(0.02, 0.02, 0.03, 1.0);
uniform vec4 hover_color : hint_color = vec4(0.75, 0.06, 0.13, 1.0);
uniform float hover : hint_range(0.0, 1.0) = 0.0;
// grid step, in the image's pixels (the dots scale with the button)
uniform float cell = 14.0;
// dots: none at "from", largest (max_radius: share of the cell) at "to"
uniform vec2 from = vec2(0.5, 0.3);
uniform vec2 to = vec2(0.5, 1.0);
uniform float max_radius : hint_range(0.0, 0.75) = 0.45;
// only pixels at least this bright get dots (the outline doesn't)
uniform float light_threshold : hint_range(0.0, 1.0) = 0.6;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec2 p = UV / TEXTURE_PIXEL_SIZE;
	float k = 0.70710678;
	vec2 q = vec2(p.x * k - p.y * k, p.x * k + p.y * k);
	vec2 cell_pos = mod(q, cell) - cell * 0.5;
	vec2 dir = to - from;
	float g = clamp(dot(UV - from, dir) / max(dot(dir, dir), 0.0001), 0.0, 1.0);
	float radius = cell * max_radius * g;
	float dot_mask = 1.0 - smoothstep(radius - 0.8, radius + 0.8, length(cell_pos));
	float light = step(light_threshold, dot(c.rgb, vec3(0.299, 0.587, 0.114)));
	vec3 col = mix(dot_color.rgb, hover_color.rgb, hover);
	c.rgb = mix(c.rgb, col, dot_mask * light);
	COLOR = c * COLOR;
}
