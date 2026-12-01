shader_type spatial;
render_mode cull_disabled;

// A generic façade of a Romagna town centre, drawn rather than modelled.
// Walls carry UV = (window bays along the wall, metres up), UV2 = (building
// seed, 1 if roof), COLOR = plaster tone with alpha = wall height / 64.
//
// Bottom to top: a stone plinth; a ground floor of doors and barred windows;
// upper floors with framed windows, shutters open or closed, a string course
// at every floor; a cornice band under the roof.

uniform float floor_h = 3.2;
uniform float lit_ratio = 0.35;
uniform float closed_ratio = 0.35;
uniform vec3 lit_color : source_color = vec3(1.0, 0.70, 0.38);
uniform float lit_energy = 2.5;

const vec3 SHUTTERS[4] = vec3[](
	vec3(0.16, 0.28, 0.18), vec3(0.30, 0.19, 0.11),
	vec3(0.30, 0.36, 0.30), vec3(0.22, 0.24, 0.20));

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
			mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

bool box(vec2 p, vec2 lo, vec2 hi) {
	return p.x > lo.x && p.x < hi.x && p.y > lo.y && p.y < hi.y;
}

void fragment() {
	vec3 plaster = pow(COLOR.rgb, vec3(2.2));
	ROUGHNESS = 0.95;
	if (UV2.y > 0.5) {
		ALBEDO = plaster;
	} else {
		float seed = UV2.x;
		float wall_h = COLOR.a * 64.0;
		float y = UV.y;
		// Plaster: blotchy, damper and darker towards the street.
		float blotch = noise(vec2(UV.x * 3.0, y * 0.8) + seed) * 0.5
				+ noise(vec2(UV.x * 11.0, y * 3.0) + seed) * 0.25;
		vec3 col = plaster * (0.82 + 0.3 * blotch);
		col *= mix(0.72, 1.0, smoothstep(0.0, 2.2, y));

		vec3 trim = mix(plaster, vec3(0.86, 0.82, 0.74), 0.6);
		vec3 shutter = SHUTTERS[int(mod(seed, 4.0))];
		float bay = fract(UV.x);
		float cell = floor(UV.x);
		float storey = floor(y / floor_h);
		float fy = fract(y / floor_h);
		float top = wall_h - 1.0;   // the last metre is cornice

		if (y < 0.6) {
			col = vec3(0.30, 0.29, 0.27) * (0.8 + 0.3 * blotch);   // plinth
		} else if (y > top) {
			col = trim * (y > wall_h - 0.35 ? 0.9 : 0.75);         // cornice
			if (y < top + 0.15) col *= 0.45;                        // its shadow line
		} else if (storey < 0.5) {
			// Ground floor: a door every few bays, barred windows otherwise.
			bool door = hash(vec2(cell, seed)) < 0.3;
			vec2 p = vec2(bay, y);
			if (door) {
				float arch = 2.6 + 0.35 * sqrt(max(0.0, 1.0 - pow((bay - 0.5) / 0.22, 2.0)));
				if (bay > 0.28 && bay < 0.72 && y < arch) {
					col = vec3(0.10, 0.06, 0.035);                  // wooden door
					if (abs(bay - 0.5) < 0.006) col *= 0.5;
				} else if (bay > 0.25 && bay < 0.75 && y < arch + 0.12) {
					col = trim;
				}
			} else if (box(p, vec2(0.34, 1.1), vec2(0.66, 2.5))) {
				col = vec3(0.02, 0.025, 0.03);
				if (fract(bay * 18.0) < 0.15) col = vec3(0.05);     // grate bars
			}
		} else {
			if (fy < 0.04 && storey >= 1.0) col = trim * 0.85;     // string course
			bool closed = hash(vec2(cell, storey) + seed * 0.37) < closed_ratio;
			bool lit = !closed && hash(vec2(cell, storey) + seed * 0.0137) < lit_ratio;
			vec2 p = vec2(bay, fy);
			if (box(p, vec2(0.33, 0.24), vec2(0.67, 0.82))) {
				col = trim;                                          // frame
			}
			if (box(p, vec2(0.36, 0.27), vec2(0.64, 0.78))) {
				if (closed) {
					col = shutter * (fract(fy * 40.0) < 0.5 ? 0.8 : 1.0);
					if (abs(bay - 0.5) < 0.004) col *= 0.5;
				} else {
					col = vec3(0.02, 0.025, 0.03);
					ROUGHNESS = 0.2;
					if (lit) {
						EMISSION = lit_color * lit_energy * (0.6 + 0.8 * hash(vec2(cell, storey) * 1.7 + seed));
						// The cross of the window frame.
						if (abs(bay - 0.5) < 0.01 || abs(fy - 0.58) < 0.01) EMISSION *= 0.15;
					}
				}
			} else if (!closed && (box(p, vec2(0.22, 0.27), vec2(0.36, 0.78))
					|| box(p, vec2(0.64, 0.27), vec2(0.78, 0.78)))) {
				col = shutter * (fract(fy * 40.0) < 0.5 ? 0.8 : 1.0);   // open shutters
			}
			if (box(p, vec2(0.32, 0.20), vec2(0.68, 0.24))) col = trim * 0.7;   // sill
		}
		ALBEDO = col;
	}
}
