shader_type canvas_item;
// A Control's own panel (its StyleBox), printed: halftone dots growing from
// "from" to "to" (0 to 1 across the panel), on the panel but not on its ink
// border (pixels close to ink_color). Dark dots on a light panel, or light
// dots on a dark one (dot_color). panel_size: the Control's size, kept up to
// date by HalftonePanel.gd. The Control's modulate (fades) still applies

uniform vec2 panel_size = vec2(300.0, 400.0);
uniform vec4 dot_color : hint_color = vec4(0.02, 0.02, 0.03, 1.0);
uniform vec4 ink_color : hint_color = vec4(0.02, 0.02, 0.03, 1.0);
uniform float cell = 9.0;
uniform float strength : hint_range(0.0, 1.0) = 0.35;
uniform vec2 from = vec2(0.3, 0.2);
uniform vec2 to = vec2(1.0, 1.0);
uniform float max_radius : hint_range(0.0, 0.75) = 0.42;

varying vec2 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	vec2 uv = local / max(panel_size, vec2(1.0));
	vec2 dir = to - from;
	float g = clamp(dot(uv - from, dir) / max(dot(dir, dir), 0.0001), 0.0, 1.0);
	float k = 0.70710678;
	vec2 q = vec2(local.x * k - local.y * k, local.x * k + local.y * k);
	vec2 cell_pos = mod(q, cell) - cell * 0.5;
	float radius = cell * max_radius * g;
	float dot_mask = 1.0 - smoothstep(radius - 0.6, radius + 0.6, length(cell_pos));
	float not_ink = step(0.06, distance(c.rgb, ink_color.rgb));
	c.rgb = mix(c.rgb, dot_color.rgb, dot_mask * strength * not_ink);
	COLOR = c;
}
