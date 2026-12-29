// MIT License - Adapted for APGE Track B (Godot 4.7, Radeon 610M friendly).
// Classic horizontal-banded gradient sun disc for synthwave/stylized horizons.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, unshaded;

uniform vec4 top_color : source_color = vec4(1.0, 0.82, 0.18, 1.0);
uniform vec4 bottom_color : source_color = vec4(1.0, 0.12, 0.48, 1.0);
uniform float band_count : hint_range(2.0, 20.0) = 7.0;
uniform float scroll_speed : hint_range(0.0, 2.0) = 0.18;

void fragment() {
	vec2 centered = UV * 2.0 - 1.0;
	float dist = length(centered);
	if (dist > 1.0) {
		discard;
	}
	float y = clamp(UV.y, 0.0, 1.0);
	vec3 grad = mix(bottom_color.rgb, top_color.rgb, y);
	// Cut clean horizontal stripes on the lower half of the sun disc.
	if (y < 0.52) {
		float stripe = fract((y + TIME * scroll_speed * 0.1) * band_count);
		float cut_width = mix(0.55, 0.08, y / 0.52);
		if (stripe < cut_width) {
			discard;
		}
	}
	ALBEDO = grad * 1.4;
}
