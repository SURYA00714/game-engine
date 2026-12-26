#version 450

layout(location = 0) in vec3 frag_normal;
layout(location = 1) in vec3 frag_color;
layout(location = 2) in float frag_depth;

layout(location = 0) out vec4 out_color;

void main() {
    vec3 n = normalize(frag_normal);
    vec3 key_dir = normalize(vec3(0.35, 0.75, 0.55));
    vec3 fill_dir = normalize(vec3(-0.4, -0.3, 0.6));

    float key = max(dot(n, key_dir), 0.0);
    float fill = max(dot(n, fill_dir), 0.0) * 0.25;
    float rim = pow(max(1.0 - abs(n.z), 0.0), 2.0) * 0.18;

    vec3 lit = frag_color * (0.14 + key * vec3(1.05, 0.90, 0.72) + fill * vec3(0.55, 0.65, 0.85))
             + rim * vec3(0.45, 0.50, 0.60);

    // Subtle depth fog matching cave interior atmosphere.
    float fog = clamp((frag_depth - 0.88) / 0.12, 0.0, 1.0);
    vec3 fog_color = vec3(0.03, 0.035, 0.045);
    out_color = vec4(mix(lit, fog_color, fog), 1.0);
}
