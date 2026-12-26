#version 450

layout(push_constant) uniform PushConstants {
    mat4 mvp;
} pc;

layout(location = 0) in vec3 in_pos;
layout(location = 1) in vec3 in_normal;
layout(location = 2) in vec3 in_color;

layout(location = 0) out vec3 frag_normal;
layout(location = 1) out vec3 frag_color;
layout(location = 2) out float frag_depth;

void main() {
    vec4 clip = pc.mvp * vec4(in_pos, 1.0);
    gl_Position = clip;
    frag_normal = in_normal;
    frag_color = in_color;
    frag_depth = clip.z / max(clip.w, 0.0001);
}
