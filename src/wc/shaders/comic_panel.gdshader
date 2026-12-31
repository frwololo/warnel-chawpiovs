shader_type canvas_item;
// Comic panel for a ColorRect (Announce stripes): a slanted parallelogram
// with an ink outline, an accent stripe along its bottom edge and halftone
// dots growing towards one side. The panel's own color is the ColorRect's
// color (Announce.set_bg_colors), its fade the node's modulate.
// shadow_mode: the same shape in a flat color, for the hard shadow behind it.

// the ColorRect's size in pixels
uniform vec2 panel_size = vec2(2000.0, 336.0);
// how far the top edge is shifted right compared to the bottom edge, in pixels
uniform float slant = 80.0;
uniform float ink_width = 6.0;
uniform vec4 ink_color : hint_color = vec4(0.02, 0.02, 0.03, 1.0);
uniform vec4 accent_color : hint_color = vec4(0.75, 0.06, 0.13, 1.0);
uniform float accent_width = 10.0;
// halftone: dots on a 45 degree grid, in the accent color, from nothing to
// full size along halftone_direction (UV space)
uniform float halftone_cell = 14.0;
uniform float halftone_strength : hint_range(0.0, 1.0) = 0.25;
uniform vec2 halftone_direction = vec2(1.0, 0.6);
uniform bool shadow_mode = false;
uniform vec4 shadow_color : hint_color = vec4(0.0, 0.0, 0.0, 0.8);

void fragment() {
	vec2 p = UV * panel_size;
	float shift = slant * (1.0 - UV.y);
	float left = shift;
	float right = panel_size.x - slant + shift;
	if (p.x < left || p.x > right) {
		discard;
	}
	float alpha = COLOR.a;
	if (shadow_mode) {
		COLOR = vec4(shadow_color.rgb, shadow_color.a * alpha);
	} else {
		vec3 col = COLOR.rgb;

		// halftone
		float c = 0.70710678;
		vec2 q = vec2(p.x * c - p.y * c, p.x * c + p.y * c);
		vec2 cell = mod(q, halftone_cell) - halftone_cell * 0.5;
		float g = clamp(dot(UV - 0.5, normalize(halftone_direction)) + 0.5, 0.0, 1.0);
		float radius = halftone_cell * 0.5 * g;
		float dot_mask = 1.0 - smoothstep(radius - 0.8, radius + 0.8, length(cell));
		col = mix(col, accent_color.rgb, dot_mask * halftone_strength);

		// accent stripe, inside the ink outline at the bottom
		float to_bottom = panel_size.y - p.y;
		if (to_bottom > ink_width && to_bottom < ink_width + accent_width) {
			col = accent_color.rgb;
		}

		// ink outline (the slanted sides: distance measured perpendicular to them)
		float side_factor = panel_size.y / length(vec2(slant, panel_size.y));
		float to_side = min(p.x - left, right - p.x) * side_factor;
		float to_edge = min(to_side, min(p.y, to_bottom));
		if (to_edge < ink_width) {
			col = ink_color.rgb;
		}
		COLOR = vec4(col, alpha);
	}
}
