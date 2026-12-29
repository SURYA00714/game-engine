// MIT License - Adapted for APGE Track B (Godot 4.7, Radeon 610M friendly).
// Animated glowing plasma collectible shader with zero texture lookups.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, unshaded;

uniform vec4 core_color : source_color = vec4(1.0, 0.85, 0.15, 1.0);
uniform vec4 edge_color : source_color = vec4(0.15, 0.95, 1.0, 1.0);
uniform float pulse_speed : hint_range(0.5, 12.0) = 5.0;
uniform float intensity : hint_range(0.5, 6.0) = 2.4;

void fragment() {
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - ndotv, 1.8);
	float pulse = 0.85 + 0.15 * sin(TIME * pulse_speed + UV.y * 12.0);
	vec3 col = mix(core_color.rgb, edge_color.rgb, rim);
	ALBEDO = col * pulse * intensity;
}
