shader_type spatial;
render_mode cull_disabled;

// Walls carry UV = (metres along the wall, metres up) and UV2 = (building
// seed, 1 if roof). Windows are drawn, not modelled: one per bay per floor,
// some of them lit.

uniform float floor_h = 3.2;
uniform float bay = 3.4;
uniform float lit_ratio = 0.3;
uniform vec3 lit_color : source_color = vec3(1.0, 0.70, 0.38);
uniform float lit_energy = 2.5;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	ROUGHNESS = 0.9;
	if (UV2.y < 0.5) {
		vec2 cell = floor(UV / vec2(bay, floor_h));
		vec2 f = fract(UV / vec2(bay, floor_h));
		if (f.x > 0.32 && f.x < 0.68 && f.y > 0.35 && f.y < 0.8) {
			ALBEDO = vec3(0.02, 0.025, 0.03);
			ROUGHNESS = 0.2;
			float h = hash(cell + vec2(UV2.x * 0.0137, UV2.x * 0.0071));
			if (h < lit_ratio) {
				// Not every lit room is the same lamp.
				EMISSION = lit_color * lit_energy * (0.6 + 0.8 * hash(cell * 1.7 + UV2.x));
			}
		}
	}
}
