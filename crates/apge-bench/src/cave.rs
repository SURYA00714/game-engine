//! Deterministic procedural rocky cave tunnel mesh generator (zero `unsafe`).

use std::f32::consts::TAU;

/// Interleaved vertex layout matching `shaders/cave.vert`.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Vertex {
    /// World-space position `[x, y, z]`.
    pub pos: [f32; 3],
    /// Inward-facing unit normal `[nx, ny, nz]`.
    pub normal: [f32; 3],
    /// Linear RGB rock albedo `[r, g, b]`.
    pub color: [f32; 3],
}

/// Generated triangle mesh for the baseline rocky cave scene.
#[derive(Debug, Clone)]
pub struct CaveMesh {
    /// Vertex buffer data.
    pub vertices: Vec<Vertex>,
    /// Triangle index list (always a multiple of 3).
    pub indices: Vec<u32>,
}

/// Deterministic integer hash mapped to `[-1.0, 1.0]`.
fn hash_signed(seed: u32, a: u32, b: u32) -> f32 {
    let mut x = seed
        .wrapping_mul(0x9E37_79B9)
        .wrapping_add(a.wrapping_mul(0x85EB_CA6B))
        .wrapping_add(b.wrapping_mul(0xC2B2_AE35));
    x ^= x >> 16;
    x = x.wrapping_mul(0x7FEB_352D);
    x ^= x >> 15;
    x = x.wrapping_mul(0x846C_A68B);
    x ^= x >> 16;
    let unit = (x as f64) / (u32::MAX as f64);
    (unit * 2.0 - 1.0) as f32
}

/// Smooth layered trigonometric displacement + deterministic rocky roughness.
fn cave_radius(seed: u32, ring: u32, seg: u32, angle: f32, z_norm: f32) -> f32 {
    let base = 4.2_f32;
    let macro_wave = 0.65 * (angle * 3.0 + z_norm * 5.0).sin()
        + 0.45 * (angle * 5.0 - z_norm * 8.0).cos()
        + 0.30 * (angle * 7.0 + z_norm * 13.0).sin();
    let rock_jitter = 0.22 * hash_signed(seed, ring, seg);
    // Slight floor flattening so the tunnel reads naturally as a cave.
    let floor_bias = if angle.sin() < -0.55 { -0.55 } else { 0.0 };
    (base + macro_wave + rock_jitter + floor_bias).max(2.2)
}

fn sub(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

fn cross(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn add(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

fn dot(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn normalize(v: [f32; 3]) -> [f32; 3] {
    let len_sq = dot(v, v);
    if len_sq <= 1e-12 {
        return [0.0, 1.0, 0.0];
    }
    let inv = len_sq.sqrt().recip();
    [v[0] * inv, v[1] * inv, v[2] * inv]
}

/// Builds a deterministic rocky cave tunnel centered along the `-Z` axis.
///
/// `rings` >= 2 and `segments` >= 3 are enforced by clamping.
pub fn generate_cave_mesh(seed: u32, rings: u32, segments: u32) -> CaveMesh {
    let rings = rings.max(2);
    let segments = segments.max(3);
    let tunnel_len = 36.0_f32;

    let mut vertices = Vec::with_capacity((rings * segments) as usize);
    let mut ring_centers = Vec::with_capacity(rings as usize);

    for r in 0..rings {
        let z_norm = (r as f32) / ((rings - 1) as f32);
        let z = -z_norm * tunnel_len;
        let cx = (z_norm * 4.5).sin() * 1.4;
        let cy = (z_norm * 3.1).cos() * 0.5;
        ring_centers.push([cx, cy, z]);

        for s in 0..segments {
            let angle = (s as f32) / (segments as f32) * TAU;
            let rad = cave_radius(seed, r, s, angle, z_norm);
            let x = cx + angle.cos() * rad;
            let y = cy + angle.sin() * rad;

            let rock_tone = 0.5 + 0.5 * hash_signed(seed ^ 0xA5A5_5A5A, r, s);
            let color = [
                0.30 + 0.16 * rock_tone,
                0.27 + 0.13 * rock_tone,
                0.24 + 0.11 * rock_tone,
            ];
            vertices.push(Vertex {
                pos: [x, y, z],
                normal: [0.0, 0.0, 0.0],
                color,
            });
        }
    }

    let mut indices = Vec::with_capacity(((rings - 1) * segments * 6) as usize);
    for r in 0..(rings - 1) {
        let row = r * segments;
        let next_row = (r + 1) * segments;
        for s in 0..segments {
            let s_next = (s + 1) % segments;
            let a = row + s;
            let b = row + s_next;
            let c = next_row + s_next;
            let d = next_row + s;
            // Winding oriented so normals point inward into the tunnel.
            indices.extend_from_slice(&[a, c, b, a, d, c]);
        }
    }

    // Accumulate smooth vertex normals.
    for tri in indices.as_chunks::<3>().0 {
        let (i0, i1, i2) = (tri[0] as usize, tri[1] as usize, tri[2] as usize);
        let p0 = vertices[i0].pos;
        let p1 = vertices[i1].pos;
        let p2 = vertices[i2].pos;
        let fnrm = cross(sub(p1, p0), sub(p2, p0));
        for idx in [i0, i1, i2] {
            vertices[idx].normal = add(vertices[idx].normal, fnrm);
        }
    }

    // Ensure every vertex normal is unit length and points inward toward its ring center.
    for r in 0..rings {
        let center = ring_centers[r as usize];
        for s in 0..segments {
            let idx = (r * segments + s) as usize;
            let mut n = normalize(vertices[idx].normal);
            let to_center = sub(center, vertices[idx].pos);
            if dot(n, to_center) < 0.0 {
                n = [-n[0], -n[1], -n[2]];
            }
            vertices[idx].normal = n;
        }
    }

    CaveMesh { vertices, indices }
}

/// Column-major 4×4 matrix multiplication (`a * b`).
pub fn mat4_mul(a: [[f32; 4]; 4], b: [[f32; 4]; 4]) -> [[f32; 4]; 4] {
    let mut out = [[0.0_f32; 4]; 4];
    for c in 0..4 {
        for r in 0..4 {
            out[c][r] =
                a[0][r] * b[c][0] + a[1][r] * b[c][1] + a[2][r] * b[c][2] + a[3][r] * b[c][3];
        }
    }
    out
}

/// Vulkan-style perspective projection matrix (`z` in `[0, 1]`, Y-flipped for Vulkan clip space).
pub fn perspective_vulkan(fov_y_rad: f32, aspect: f32, near: f32, far: f32) -> [[f32; 4]; 4] {
    let f = (fov_y_rad * 0.5).tan().recip();
    let inv_range = (near - far).recip();
    [
        [f / aspect, 0.0, 0.0, 0.0],
        [0.0, -f, 0.0, 0.0],
        [0.0, 0.0, far * inv_range, -1.0],
        [0.0, 0.0, (far * near) * inv_range, 0.0],
    ]
}

/// Right-handed look-at view matrix.
pub fn look_at(eye: [f32; 3], target: [f32; 3], up: [f32; 3]) -> [[f32; 4]; 4] {
    let f = normalize(sub(target, eye));
    let s = normalize(cross(f, up));
    let u = cross(s, f);
    [
        [s[0], u[0], -f[0], 0.0],
        [s[1], u[1], -f[1], 0.0],
        [s[2], u[2], -f[2], 0.0],
        [-dot(s, eye), -dot(u, eye), dot(f, eye), 1.0],
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cave_mesh_is_deterministic_and_valid() {
        let m1 = generate_cave_mesh(42, 48, 32);
        let m2 = generate_cave_mesh(42, 48, 32);
        assert_eq!(m1.vertices, m2.vertices);
        assert_eq!(m1.indices, m2.indices);
        assert_eq!(m1.indices.len() % 3, 0);
        let vlen = m1.vertices.len() as u32;
        assert!(m1.indices.iter().all(|&i| i < vlen));
        for v in &m1.vertices {
            assert!(v.pos.iter().all(|c| c.is_finite()));
            assert!(v.normal.iter().all(|c| c.is_finite()));
            let nlen = dot(v.normal, v.normal).sqrt();
            assert!((nlen - 1.0).abs() < 1e-3);
        }
    }

    #[test]
    fn different_seeds_produce_different_geometry() {
        let a = generate_cave_mesh(1, 16, 16);
        let b = generate_cave_mesh(2, 16, 16);
        assert_ne!(a.vertices, b.vertices);
    }
}
