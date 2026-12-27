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
// Split mode (split_mode, the "split" defeat effect): the shader is on a
// sprite showing a picture of the card (captured from the screen, with
// transparent padding around it: content_pad pixels, the texture being
// tex_size pixels), card_size is the picture's size and unit the card's
// width, in pixels. The two sides of the rip can be pushed apart
// (separation, in card widths, along the rip's normal) and turned
// (kick, degrees, opposite ways).

uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float random_seed = 0.0;
uniform vec2 inv_x = vec2(1.0, 0.0);
uniform vec2 inv_y = vec2(0.0, 1.0);
uniform vec2 inv_origin = vec2(0.0, 0.0);
uniform vec2 card_size = vec2(150.0, 210.0);

// split mode
uniform bool split_mode = false;
uniform vec2 tex_size = vec2(150.0, 210.0);
uniform vec2 content_pad = vec2(0.0, 0.0);
uniform float unit = 150.0;
uniform float separation = 0.0;
uniform float kick = 0.0;
// split mode: the halves turn sepia as the card is torn, and back to their
// colors as the rip closes up (sepia_strength: 0 none, 1 full sepia once
// torn). sepia_dark and sepia_light: the tone of the darkest and lightest
// parts
uniform float sepia_strength : hint_range(0.0, 1.0) = 1.0;
uniform vec4 sepia_dark : hint_color = vec4(0.18, 0.11, 0.05, 1.0);
uniform vec4 sepia_light : hint_color = vec4(1.0, 0.93, 0.76, 1.0);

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

// The rip at q (centered card coordinates, in card widths; size: the card's
// size in card widths). along: where along the rip (0 where it starts, 1 at
// the other edge). side: distance across the rip, signed (> 0 on one side,
// < 0 on the other). half_gap: half the opening there (0 where the rip
// hasn't got yet). ripped: the rip got there
void rip_at(vec2 q, vec2 size, out float along, out float side,
		out float half_gap, out bool ripped, out float shift) {
	float angle = radians(mix(angle_min, angle_max, hash(random_seed * 13.7 + 1.3)));
	float max_gap = mix(gap_min, gap_max, hash(random_seed * 7.1 + 4.2));
	float offset = (hash(random_seed * 3.3 + 9.1) * 2.0 - 1.0) * max_offset;
	shift = hash(random_seed * 5.9 + 2.7) * 100.0;
	float s = sin(angle);
	float co = cos(angle);
	vec2 r = vec2(co * q.x + s * q.y, -s * q.x + co * q.y);
	float extent = 0.5 * (abs(s) * size.x + abs(co) * size.y);
	along = clamp((r.y + extent) / (2.0 * extent), 0.0, 1.0);
	float across = r.x - offset;
	// the rip runs from its edge to the other during the first 60%
	float rip_length = clamp(progress / 0.6, 0.0, 1.0);
	// the jagged line: big zigzags plus small teeth
	float line = jag * (noise1(along * 6.0 + shift) - 0.5) * 2.0
			+ jag * 0.35 * (noise1(along * 40.0 + shift) - 0.5);
	// it opens up as it goes, wider where it started
	half_gap = 0.5 * (0.25 + 0.75 * progress) * max_gap
			* (1.0 - 0.5 * along)
			* clamp((rip_length - along) * 4.0, 0.0, 1.0);
	side = across - line;
	ripped = along < rip_length;
}

// the rip's edges on a pixel of color c, at edge (distance from the rip's
// opening, in card widths)
vec3 rip_edge(vec3 c, float edge, float along, float across, float shift) {
	// the edges grow in with the rip
	float grow = clamp(progress * 4.0, 0.0, 1.0);
	// ragged band of tear color
	float ragged = noise1(along * 90.0 + across * 13.0 + shift);
	if (edge < fiber_width * ragged * grow) {
		return tear_color.rgb;
	} else if (glow_width > 0.0) {
		// then a glow fading out
		float g = 1.0 - clamp(edge / glow_width, 0.0, 1.0);
		return mix(c, tear_color.rgb, g * glow_strength * grow);
	}
	return c;
}

vec2 rotated(vec2 v, float a) {
	float s = sin(a);
	float co = cos(a);
	return vec2(co * v.x - s * v.y, s * v.x + co * v.y);
}

// split mode: the pixel at q (centered, in card widths) from the half on
// side sd (1 or -1) of the rip, pushed and turned away; alpha 0 if none
vec4 split_half(sampler2D tex, vec2 q, float sd) {
	float angle = radians(mix(angle_min, angle_max, hash(random_seed * 13.7 + 1.3)));
	vec2 normal = vec2(cos(angle), sin(angle));
	// where that pixel was on the card before the half moved
	vec2 src = rotated(q - sd * normal * separation, -sd * radians(kick));
	vec2 size = card_size / unit;
	vec2 cuv = src / size + 0.5;
	if (cuv.x < 0.0 || cuv.x > 1.0 || cuv.y < 0.0 || cuv.y > 1.0) {
		return vec4(0.0);
	}
	float along;
	float side;
	float half_gap;
	bool ripped;
	float shift;
	rip_at(src, size, along, side, half_gap, ripped, shift);
	// only this half's side of the rip (the whole card until it's ripped)
	if (ripped && side * sd <= half_gap) {
		return vec4(0.0);
	}
	if (!ripped && side * sd < 0.0) {
		return vec4(0.0);
	}
	vec4 c = texture(tex, (cuv * card_size + content_pad) / tex_size);
	// sepia: the picture's brightness, between the two sepia tones
	float lum = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	vec3 sepia = mix(sepia_dark.rgb, sepia_light.rgb, lum);
	c.rgb = mix(c.rgb, sepia, sepia_strength * clamp(progress, 0.0, 1.0));
	if (ripped) {
		c.rgb = rip_edge(c.rgb, abs(side) - half_gap, along, side, shift);
	}
	return c;
}

void fragment() {
	if (split_mode) {
		vec2 q = (UV * tex_size - content_pad - card_size * 0.5) / unit;
		vec4 c = split_half(TEXTURE, q, 1.0);
		if (c.a <= 0.0) {
			c = split_half(TEXTURE, q, -1.0);
		}
		COLOR = c * COLOR;
	} else {
		vec4 c = texture(TEXTURE, UV) * COLOR;
		vec2 local = inv_x * canvas_pos.x + inv_y * canvas_pos.y + inv_origin;
		// the card's coordinates, centered, in card widths
		vec2 q = (local - card_size * 0.5) / card_size.x;
		float along;
		float side;
		float half_gap;
		bool ripped;
		float shift;
		rip_at(q, card_size / card_size.x, along, side, half_gap, ripped, shift);
		if (ripped) {
			if (abs(side) < half_gap) {
				c.a = 0.0;
			} else {
				c.rgb = rip_edge(c.rgb, abs(side) - half_gap, along, side, shift);
			}
		}
		COLOR = c;
	}
}
