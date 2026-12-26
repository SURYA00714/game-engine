//! Small-scope analytic SDF carve and Marching Tetrahedra extractor (Phase 6).
//!
//! Pure safe Rust (`unsafe_code = deny`), zero external dependencies.
//! Separately measures field evaluation cost and mesh extraction cost so Phase 7
//! can compare SDF honestly against the Phase 3 procedural mesh baseline.

use std::time::Instant;

use crate::cave::{CaveMesh, Vertex};

/// Maximum grid resolution per axis (keeps RAM bounded on 7 GiB shared hardware).
pub const MAX_SDF_RES: u32 = 64;

/// Spherical subtraction carve applied to the analytic SDF.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SdfCarve {
    /// Center of the subtracted sphere in world space.
    pub center: [f32; 3],
    /// Positive radius of the carved cavity.
    pub radius: f32,
}

/// Timing and geometry metrics for one SDF evaluation + extraction run.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SdfStats {
    /// Number of grid samples evaluated.
    pub samples: u64,
    /// Time spent evaluating the scalar field (ms).
    pub eval_ms: f64,
    /// Time spent extracting triangles and computing gradient normals (ms).
    pub extract_ms: f64,
    /// Total pipeline cost (`eval_ms + extract_ms`).
    pub total_ms: f64,
    /// Output vertex count.
    pub vertices: u64,
    /// Output triangle count.
    pub triangles: u64,
}

/// Evaluates an analytic rocky slab SDF with optional spherical carve.
/// Negative = inside solid rock, positive = open air.
fn eval_sdf(p: [f32; 3], carve: Option<SdfCarve>) -> f32 {
    // Undulating rock surface centered near y = 0 inside a bounded block.
    let undulation =
        0.45 * (p[0] * 0.8).sin() * (p[2] * 0.7).cos() + 0.25 * (p[0] * 1.6 + p[2] * 1.3).sin();
    let d_slab = p[1] - undulation;
    let Some(c) = carve else {
        return d_slab;
    };
    let dx = p[0] - c.center[0];
    let dy = p[1] - c.center[1];
    let dz = p[2] - c.center[2];
    let d_sphere = (dx * dx + dy * dy + dz * dz).sqrt() - c.radius;
    // Boolean subtraction: inside rock AND outside carved sphere.
    d_slab.max(-d_sphere)
}

fn sdf_normal(p: [f32; 3], carve: Option<SdfCarve>) -> [f32; 3] {
    let eps = 0.04_f32;
    let gx = eval_sdf([p[0] + eps, p[1], p[2]], carve) - eval_sdf([p[0] - eps, p[1], p[2]], carve);
    let gy = eval_sdf([p[0], p[1] + eps, p[2]], carve) - eval_sdf([p[0], p[1] - eps, p[2]], carve);
    let gz = eval_sdf([p[0], p[1], p[2] + eps], carve) - eval_sdf([p[0], p[1], p[2] - eps], carve);
    let len_sq = gx * gx + gy * gy + gz * gz;
    if len_sq <= 1e-12 {
        return [0.0, 1.0, 0.0];
    }
    let inv = len_sq.sqrt().recip();
    [gx * inv, gy * inv, gz * inv]
}

fn interp(p1: [f32; 3], v1: f32, p2: [f32; 3], v2: f32) -> [f32; 3] {
    let denom = v2 - v1;
    let t = if denom.abs() < 1e-6 {
        0.5
    } else {
        (-v1 / denom).clamp(0.0, 1.0)
    };
    [
        p1[0] + t * (p2[0] - p1[0]),
        p1[1] + t * (p2[1] - p1[1]),
        p1[2] + t * (p2[2] - p1[2]),
    ]
}

fn push_tri(
    vertices: &mut Vec<Vertex>,
    indices: &mut Vec<u32>,
    a: [f32; 3],
    b: [f32; 3],
    c: [f32; 3],
    carve: Option<SdfCarve>,
) {
    let base = vertices.len() as u32;
    for pos in [a, b, c] {
        let normal = sdf_normal(pos, carve);
        let tone = (0.34 + 0.12 * normal[1]).clamp(0.18, 0.52);
        vertices.push(Vertex {
            pos,
            normal,
            color: [tone * 1.05, tone * 0.90, tone * 0.78],
        });
    }
    indices.extend_from_slice(&[base, base + 1, base + 2]);
}

/// Extracts the zero-isosurface of a single tetrahedron using linear edge interpolation.
fn polygonize_tet(
    pts: [[f32; 3]; 4],
    vals: [f32; 4],
    carve: Option<SdfCarve>,
    vertices: &mut Vec<Vertex>,
    indices: &mut Vec<u32>,
) {
    let mut inside = [0_usize; 4];
    let mut outside = [0_usize; 4];
    let mut n_in = 0_usize;
    let mut n_out = 0_usize;

    for (i, &v) in vals.iter().enumerate() {
        if v < 0.0 {
            inside[n_in] = i;
            n_in += 1;
        } else {
            outside[n_out] = i;
            n_out += 1;
        }
    }

    match n_in {
        1 => {
            let i0 = inside[0];
            let a = interp(pts[i0], vals[i0], pts[outside[0]], vals[outside[0]]);
            let b = interp(pts[i0], vals[i0], pts[outside[1]], vals[outside[1]]);
            let c = interp(pts[i0], vals[i0], pts[outside[2]], vals[outside[2]]);
            push_tri(vertices, indices, a, b, c, carve);
        }
        3 => {
            let o0 = outside[0];
            let a = interp(pts[o0], vals[o0], pts[inside[0]], vals[inside[0]]);
            let b = interp(pts[o0], vals[o0], pts[inside[1]], vals[inside[1]]);
            let c = interp(pts[o0], vals[o0], pts[inside[2]], vals[inside[2]]);
            push_tri(vertices, indices, a, c, b, carve);
        }
        2 => {
            let (i0, i1) = (inside[0], inside[1]);
            let (o0, o1) = (outside[0], outside[1]);
            let a = interp(pts[i0], vals[i0], pts[o0], vals[o0]);
            let b = interp(pts[i0], vals[i0], pts[o1], vals[o1]);
            let c = interp(pts[i1], vals[i1], pts[o0], vals[o0]);
            let d = interp(pts[i1], vals[i1], pts[o1], vals[o1]);
            push_tri(vertices, indices, a, b, c, carve);
            push_tri(vertices, indices, b, d, c, carve);
        }
        _ => {}
    }
}

/// Evaluates the SDF over a cubic region of `res^3` cells and extracts a `CaveMesh`.
pub fn extract_sdf_chunk(
    res: u32,
    extent: f32,
    carve: Option<SdfCarve>,
) -> Result<(CaveMesh, SdfStats), String> {
    if !(2..=MAX_SDF_RES).contains(&res) {
        return Err(format!("SDF resolution must be in 2..={MAX_SDF_RES}"));
    }
    if !extent.is_finite() || extent <= 0.0 {
        return Err(String::from("SDF extent must be finite and positive"));
    }

    let n = (res + 1) as usize;
    let half = extent * 0.5;
    let step = extent / (res as f32);
    let total_samples = n * n * n;

    let eval_start = Instant::now();
    let mut field = Vec::with_capacity(total_samples);
    for z in 0..n {
        let wz = -half + (z as f32) * step;
        for y in 0..n {
            let wy = -half + (y as f32) * step;
            for x in 0..n {
                let wx = -half + (x as f32) * step;
                field.push(eval_sdf([wx, wy, wz], carve));
            }
        }
    }
    let eval_ms = eval_start.elapsed().as_secs_f64() * 1_000.0;

    let extract_start = Instant::now();
    let mut vertices = Vec::new();
    let mut indices = Vec::new();
    let idx = |x: usize, y: usize, z: usize| -> usize { x + y * n + z * n * n };
    let tets: [[usize; 4]; 6] = [
        [0, 5, 1, 6],
        [0, 1, 2, 6],
        [0, 2, 3, 6],
        [0, 3, 7, 6],
        [0, 7, 4, 6],
        [0, 4, 5, 6],
    ];
    let offsets: [[usize; 3]; 8] = [
        [0, 0, 0],
        [1, 0, 0],
        [1, 1, 0],
        [0, 1, 0],
        [0, 0, 1],
        [1, 0, 1],
        [1, 1, 1],
        [0, 1, 1],
    ];

    for z in 0..(res as usize) {
        for y in 0..(res as usize) {
            for x in 0..(res as usize) {
                let mut corner_p = [[0.0_f32; 3]; 8];
                let mut corner_v = [0.0_f32; 8];
                let mut has_neg = false;
                let mut has_pos = false;
                for c in 0..8 {
                    let (ox, oy, oz) = (x + offsets[c][0], y + offsets[c][1], z + offsets[c][2]);
                    let v = field[idx(ox, oy, oz)];
                    corner_v[c] = v;
                    if v < 0.0 {
                        has_neg = true;
                    } else {
                        has_pos = true;
                    }
                    corner_p[c] = [
                        -half + (ox as f32) * step,
                        -half + (oy as f32) * step,
                        -half + (oz as f32) * step,
                    ];
                }
                if !(has_neg && has_pos) {
                    continue;
                }
                for tet in tets {
                    let pts = [
                        corner_p[tet[0]],
                        corner_p[tet[1]],
                        corner_p[tet[2]],
                        corner_p[tet[3]],
                    ];
                    let vals = [
                        corner_v[tet[0]],
                        corner_v[tet[1]],
                        corner_v[tet[2]],
                        corner_v[tet[3]],
                    ];
                    polygonize_tet(pts, vals, carve, &mut vertices, &mut indices);
                }
            }
        }
    }
    let extract_ms = extract_start.elapsed().as_secs_f64() * 1_000.0;

    let mesh = CaveMesh { vertices, indices };
    let stats = SdfStats {
        samples: total_samples as u64,
        eval_ms,
        extract_ms,
        total_ms: eval_ms + extract_ms,
        vertices: mesh.vertices.len() as u64,
        triangles: (mesh.indices.len() / 3) as u64,
    };
    Ok((mesh, stats))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sdf_extract_produces_valid_geometry_and_carve_changes_output() -> Result<(), String> {
        let (base, bstats) = extract_sdf_chunk(16, 8.0, None)?;
        let carve = SdfCarve {
            center: [0.0, 0.2, 0.0],
            radius: 1.8,
        };
        let (carved, cstats) = extract_sdf_chunk(16, 8.0, Some(carve))?;

        assert!(bstats.triangles > 0);
        assert!(cstats.triangles > 0);
        assert_ne!(base.vertices.len(), carved.vertices.len());
        for v in &carved.vertices {
            assert!(v.pos.iter().all(|c| c.is_finite()));
            assert!(v.normal.iter().all(|c| c.is_finite()));
        }
        Ok(())
    }

    #[test]
    fn sdf_rejects_invalid_resolution() {
        assert!(extract_sdf_chunk(1, 8.0, None).is_err());
        assert!(extract_sdf_chunk(999, 8.0, None).is_err());
        assert!(extract_sdf_chunk(8, 0.0, None).is_err());
    }
}
