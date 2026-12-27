shader_type canvas_item;
// Defeat effect: the card is torn in two along a jagged line. progress 0:
// whole card. The rip runs across the card from one edge, then opens up at
// progress 1, its edges bright red like a wound (wound_color). Played backwards,
// the rip closes up.
// Each card's rip is different: random_seed (0 - 1, set by the card) picks
// its orientation (between angle_min and angle_max), its width (between
// gap_min and gap_max), where it crosses the card and its zigzags.
// The material is set on the card, and its children use it
// (use_parent_material): each child is drawn with it. The card's own
// coordinates come from the canvas position and inv_x, inv_y, inv_origin
// (the inverse of the card's transform on the canvas, set every frame), so
// the rip spans the whole card.

uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float random_seed = 0.0;
uniform vec2 inv_x = vec2(1.0, 0.0);
uniform vec2 inv_y = vec2(0.0, 1.0);
uniform vec2 inv_origin = vec2(0.0, 0.0);
uniform vec2 card_size = vec2(150.0, 210.0);

// orientation of the rip, in degrees (0: from the top down)
uniform float angle_min = 0.0;
uniform float angle_max = 360.0;
// width of the rip once open, in card widths
uniform float gap_min = 0.15;
uniform float gap_max = 0.4;
// how far from the card's center the rip may cross, in card widths
uniform float max_offset = 0.15;
uniform float jag = 0.08;
// the rip's edges: ragged band of wound_color (fiber_width wide), then a
// glow of it fading out over glow_width (glow_strength: 0 none, 1 full)
uniform vec4 tear_color : hint_color = vec4(0.95, 0.92, 0.85, 1.0);
uniform float fiber_width = 0.025;
uniform float glow_width = 0.07;
uniform float glow_strength : hint_range(0.0, 1.0) = 0.0;

varying vec2 canvas_pos;

float hash(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}

float noise1(float p) {
	float i = floor(p);
	float f = fract(p);
	return mix(hash(i), hash(i + 1.0), f * f * (3.0 - 2.0 * f));
}

void vertex() {
	canvas_pos = (WORLD_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	vec2 local = inv_x * canvas_pos.x + inv_y * canvas_pos.y + inv_origin;
	// the card's coordinates, centered, in card widths
	vec2 q = (local - card_size * 0.5) / card_size.x;
	float aspect = card_size.y / card_size.x;

	// this card's rip
	float angle = radians(mix(angle_min, angle_max, hash(random_seed * 13.7 + 1.3)));
	float max_gap = mix(gap_min, gap_max, hash(random_seed * 7.1 + 4.2));
	float offset = (hash(random_seed * 3.3 + 9.1) * 2.0 - 1.0) * max_offset;
	float noise_shift = hash(random_seed * 5.9 + 2.7) * 100.0;

	// along: where along the rip (0 where it starts, 1 at the other edge),
	// across: distance across it
	float s = sin(angle);
	float co = cos(angle);
	vec2 r = vec2(co * q.x + s * q.y, -s * q.x + co * q.y);
	float extent = 0.5 * (abs(s) + abs(co) * aspect);
	float along = clamp((r.y + extent) / (2.0 * extent), 0.0, 1.0);
	float across = r.x - offset;

	// the rip runs from its edge to the other during the first 60%
	float rip_length = clamp(progress / 0.6, 0.0, 1.0);
	// the jagged line: big zigzags plus small teeth
	float line = jag * (noise1(along * 6.0 + noise_shift) - 0.5) * 2.0
			+ jag * 0.35 * (noise1(along * 40.0 + noise_shift) - 0.5);
	// it opens up as it goes, wider where it started
	float opening = (0.25 + 0.75 * progress) * max_gap
			* (1.0 - 0.5 * along)
			* clamp((rip_length - along) * 4.0, 0.0, 1.0);
	float dist = abs(across - line);
	if (along < rip_length) {
		if (dist < opening * 0.5) {
			c.a = 0.0;
		} else {
			// the edges grow in with the rip
			float grow = clamp(progress * 4.0, 0.0, 1.0);
			float edge = dist - opening * 0.5;
			// ragged band of wound color
			float ragged = noise1(along * 90.0 + across * 13.0 + noise_shift);
			if (edge < fiber_width * ragged * grow) {
				c.rgb = tear_color.rgb;
			} else if (glow_width > 0.0) {
				// then a glow fading out
				float g = 1.0 - clamp(edge / glow_width, 0.0, 1.0);
				c.rgb = mix(c.rgb, tear_color.rgb, g * glow_strength * grow);
			}
		}
	}
	COLOR = c;
}
