// MIT License - Adapted for APGE Track B (Godot 4.7, Radeon 610M friendly).
// Procedural scrolling grid with zero texture lookups.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec4 base_color : source_color = vec4(0.03, 0.03, 0.08, 1.0);
uniform vec4 line_color : source_color = vec4(0.0, 0.85, 1.0, 1.0);
uniform vec4 cross_color : source_color = vec4(0.95, 0.12, 0.58, 1.0);
uniform float grid_scale : hint_range(0.5, 20.0) = 2.0;
uniform float line_width : hint_range(0.01, 0.25) = 0.05;
uniform float scroll_speed : hint_range(0.0, 30.0) = 4.0;
uniform float glow_energy : hint_range(0.0, 6.0) = 1.8;

void fragment() {
	vec2 uv = UV * grid_scale;
	uv.y -= TIME * scroll_speed;
	vec2 cell = abs(fract(uv - 0.5) - 0.5);
	vec2 fw = max(fwidth(uv), vec2(0.001));
	vec2 grid = 1.0 - smoothstep(line_width - fw, line_width + fw, cell);

	vec3 col = base_color.rgb;
	vec3 emit = line_color.rgb * grid.x + cross_color.rgb * grid.y * 0.65;
	ALBEDO = col + emit * 0.25;
	EMISSION = emit * glow_energy;
	ROUGHNESS = 0.28;
	METALLIC = 0.35;
}
