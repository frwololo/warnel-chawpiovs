shader_type canvas_item;
// Background of an announce (ColorRect): a light veil and speed lines
// radiating from the center, redrawn flicker_fps times per second. Color and
// strength are the ColorRect's color (Announce.set_bg_color): a transparent
// color shows nothing.

uniform vec2 rect_size = vec2(6000.0, 1080.0);
uniform vec2 center = vec2(0.5, 0.5);
uniform float rays = 120.0;
// widest line, as a fraction of its sector
uniform float ray_width : hint_range(0.0, 1.0) = 0.45;
// clear area around the center, as a fraction of the height
uniform float inner_radius = 0.45;
uniform float flicker_fps = 12.0;
// share of the color's alpha drawn everywhere (the rest only on the lines)
uniform float veil : hint_range(0.0, 1.0) = 0.25;

float hash(float n) {
	return fract(sin(n) * 43758.5453);
}

void fragment() {
	vec2 p = (UV - center) * rect_size;
	float angle = atan(p.y, p.x) / 6.2831853 + 0.5;
	float sector = floor(angle * rays);
	float frame = floor(TIME * flicker_fps);
	float w = ray_width * hash(sector * 1.37 + frame * 17.0);
	float pos = fract(angle * rays);
	float line = 1.0 - smoothstep(w * 0.5 - 0.05, w * 0.5, abs(pos - 0.5));
	float dist = length(p) / rect_size.y;
	float start = inner_radius + 0.15 * hash(sector * 3.1 + frame);
	line *= smoothstep(start, start + 0.15, dist);
	COLOR = vec4(COLOR.rgb, COLOR.a * (veil + (1.0 - veil) * line));
}
