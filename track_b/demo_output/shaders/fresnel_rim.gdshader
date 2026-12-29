// MIT License - Adapted for APGE Track B (Godot 4.7, Radeon 610M friendly).
// Metallic hull shader with cheap Fresnel edge rim glow for readable silhouettes.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec4 base_color : source_color = vec4(0.10, 0.12, 0.18, 1.0);
uniform vec4 rim_color : source_color = vec4(0.0, 0.90, 1.0, 1.0);
uniform float rim_power : hint_range(0.5, 8.0) = 2.6;
uniform float rim_intensity : hint_range(0.0, 6.0) = 2.2;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.25;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.72;

void fragment() {
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - ndotv, rim_power);
	ALBEDO = base_color.rgb;
	EMISSION = rim_color.rgb * rim * rim_intensity;
	ROUGHNESS = roughness_val;
	METALLIC = metallic_val;
}
