shader_type spatial;

// Miniature façades: plaster from the vertex colour, a grid of small windows
// with shutters, shop fronts on the ground floor. Read from a distance, so
// every detail is a flat patch of colour, no relief.
//
// UV.x counts window bays along the wall (whole bays, see diorama.gd; -1 on
// walls too short for one), UV.y is
// metres above the ground. UV2.x is a per-building seed, UV2.y the wall height.

uniform float floor_height = 3.2;
uniform float plinth = 0.5;
uniform vec3 glass = vec3(0.10, 0.11, 0.12);
uniform vec3 shop = vec3(0.16, 0.13, 0.11);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec3 wall = COLOR.rgb;
	float y = UV.y;
	float h = UV2.y;
	float seed = UV2.x;
	vec2 cell = vec2(fract(UV.x), fract(y / floor_height));
	float bay = floor(UV.x);
	float storey = floor(y / floor_height);
	vec3 col = wall;

	// Shutters: one colour per building, the usual Romagna greens and browns.
	float s = hash(vec2(seed, 7.0));
	vec3 shutter = s < 0.45 ? vec3(0.20, 0.36, 0.25)
			: s < 0.75 ? vec3(0.36, 0.24, 0.16)
			: vec3(0.55, 0.53, 0.48);

	bool top_band = y > h - 0.7;
	if (y < plinth) {
		col = wall * 0.72;
	} else if (top_band) {
		col = wall * (y > h - 0.25 ? 0.78 : 1.06);   // cornice and its shadow line
	} else if (UV.x >= 0.0) {   // walls too short for a bay carry U = -1
		if (storey < 0.5) {
			// Ground floor: a shop front, a door or a plain wall.
			float r = hash(vec2(seed, bay));
			if (r < 0.55 && cell.x > 0.18 && cell.x < 0.82 && cell.y < 0.78 && y > plinth) {
				col = r < 0.3 ? shop : glass;
			}
		} else if (y < h - 1.2) {
			// Window with its sill, flanked by shutters open against the wall,
			// or closed over it.
			bool win = cell.x > 0.36 && cell.x < 0.64 && cell.y > 0.28 && cell.y < 0.78;
			bool side = cell.y > 0.28 && cell.y < 0.78 &&
					((cell.x > 0.22 && cell.x < 0.35) || (cell.x > 0.65 && cell.x < 0.78));
			bool sill = cell.x > 0.34 && cell.x < 0.66 && cell.y > 0.24 && cell.y < 0.28;
			bool closed = hash(vec2(bay + seed, storey)) < 0.35;
			if (win) {
				col = closed ? shutter * 0.9 : glass;
			} else if (side && !closed) {
				col = shutter;
			} else if (sill) {
				col = wall * 1.12;
			}
		}
	}
	// Weathering: a little darker towards the ground.
	col *= mix(0.9, 1.0, clamp(y / 6.0, 0.0, 1.0));
	ALBEDO = col;
	ROUGHNESS = 0.95;
}
