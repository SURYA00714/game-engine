//! Adaptive per-chunk representation policy (Phase 8).
//!
//! Pure safe Rust (`unsafe_code = deny`). Defaults chunks to the fast heightfield
//! mesh representation (`ChunkRepr::Mesh`) and promotes only chunks whose edits
//! exceed a volumetric carve threshold to `ChunkRepr::Sdf`, bounded by a strict cap.

use std::time::Instant;

use crate::chunk::{ChunkWorld, EditSphere};
use crate::sdf::{SdfCarve, extract_sdf_chunk};

/// Active geometric representation assigned to a single chunk.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChunkRepr {
    /// Fast procedural heightfield mesh (default for uncarved/shallow regions).
    Mesh,
    /// Analytic SDF + Marching Tetrahedra (for deep volumetric carves/overhangs).
    Sdf,
}

/// Policy controlling when a chunk is promoted from `Mesh` to `Sdf`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct AdaptivePolicy {
    /// Minimum carve depth/radius required to justify SDF promotion.
    pub promote_depth_threshold: f32,
    /// Hard ceiling on how many chunks may be promoted to SDF simultaneously.
    pub max_sdf_chunks: usize,
}

impl Default for AdaptivePolicy {
    fn default() -> Self {
        Self {
            promote_depth_threshold: 1.0,
            max_sdf_chunks: 4,
        }
    }
}

/// Classifies a single chunk based on edit intensity and remaining SDF budget.
pub fn select_representation(
    carve_depth: f32,
    current_sdf_count: usize,
    policy: AdaptivePolicy,
) -> ChunkRepr {
    if carve_depth.is_finite()
        && carve_depth >= policy.promote_depth_threshold
        && current_sdf_count < policy.max_sdf_chunks
    {
        ChunkRepr::Sdf
    } else {
        ChunkRepr::Mesh
    }
}

/// Measured comparison between an all-SDF workload and the adaptive Mesh+SDF policy.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct AdaptiveReport {
    /// Number of chunks evaluated in the mixed workload.
    pub total_chunks: u64,
    /// Chunks kept on fast `Mesh`.
    pub mesh_chunks: u64,
    /// Chunks promoted to `Sdf`.
    pub sdf_chunks: u64,
    /// Total time (ms) if every chunk used SDF extraction.
    pub all_sdf_ms: f64,
    /// Total triangles produced if every chunk used SDF extraction.
    pub all_sdf_tris: u64,
    /// Total time (ms) under the adaptive policy.
    pub adaptive_ms: f64,
    /// Total triangles produced under the adaptive policy.
    pub adaptive_tris: u64,
}

/// Runs a declared 16-chunk mixed workload (14 shallow/untouched + 2 deep carves).
pub fn run_mixed_workload(seed: u32, policy: AdaptivePolicy) -> Result<AdaptiveReport, String> {
    // 14 shallow edits (< 1.0) and 2 deep volumetric carves (>= 1.0).
    let depths: [f32; 16] = [
        0.0, 0.2, 0.3, 0.0, 1.8, 0.4, 0.0, 0.25, 0.1, 0.0, 2.0, 0.35, 0.0, 0.15, 0.2, 0.0,
    ];
    let sdf_res = 16_u32;
    let extent = 8.0_f32;

    // 1. All-SDF baseline (every chunk pays SDF extraction cost).
    let all_start = Instant::now();
    let mut all_sdf_tris = 0_u64;
    for &d in &depths {
        let carve = (d > 0.0).then_some(SdfCarve {
            center: [0.0, 0.2, 0.0],
            radius: d.max(0.4),
        });
        let (_, stats) = extract_sdf_chunk(sdf_res, extent, carve)?;
        all_sdf_tris += stats.triangles;
    }
    let all_sdf_ms = all_start.elapsed().as_secs_f64() * 1_000.0;

    // 2. Adaptive Mesh+SDF policy.
    let mut world = ChunkWorld::new(seed, extent, [4, 2, 2])?;
    let adapt_start = Instant::now();
    let mut mesh_chunks = 0_u64;
    let mut sdf_chunks = 0_u64;
    let mut adaptive_tris = 0_u64;

    for (i, &d) in depths.iter().enumerate() {
        let repr = select_representation(d, sdf_chunks as usize, policy);
        match repr {
            ChunkRepr::Sdf => {
                let carve = Some(SdfCarve {
                    center: [0.0, 0.2, 0.0],
                    radius: d,
                });
                let (_, stats) = extract_sdf_chunk(sdf_res, extent, carve)?;
                adaptive_tris += stats.triangles;
                sdf_chunks += 1;
            }
            ChunkRepr::Mesh => {
                let x = ((i % 4) as f32) * extent + 4.0;
                let y = (((i / 4) % 2) as f32) * extent + 4.0;
                let z = (((i / 8) % 2) as f32) * extent + 4.0;
                let edit = EditSphere::new([x, y, z], 0.5, d.max(0.05))?;
                world.apply_edit(edit)?;
                let stats = world.process_dirty_queue()?;
                adaptive_tris += stats.triangles_rebuilt;
                mesh_chunks += 1;
            }
        }
    }
    let adaptive_ms = adapt_start.elapsed().as_secs_f64() * 1_000.0;

    Ok(AdaptiveReport {
        total_chunks: depths.len() as u64,
        mesh_chunks,
        sdf_chunks,
        all_sdf_ms,
        all_sdf_tris,
        adaptive_ms,
        adaptive_tris,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn policy_promotes_only_deep_edits_within_cap() {
        let policy = AdaptivePolicy {
            promote_depth_threshold: 1.0,
            max_sdf_chunks: 1,
        };
        assert_eq!(select_representation(0.4, 0, policy), ChunkRepr::Mesh);
        assert_eq!(select_representation(1.5, 0, policy), ChunkRepr::Sdf);
        // Once cap is reached, even deep carves fall back safely to Mesh.
        assert_eq!(select_representation(2.0, 1, policy), ChunkRepr::Mesh);
        assert_eq!(select_representation(f32::NAN, 0, policy), ChunkRepr::Mesh);
    }

    #[test]
    fn adaptive_beats_all_sdf_on_mixed_workload() -> Result<(), String> {
        let report = run_mixed_workload(42, AdaptivePolicy::default())?;
        assert_eq!(report.total_chunks, 16);
        assert_eq!(report.sdf_chunks, 2);
        assert_eq!(report.mesh_chunks, 14);
        assert!(
            report.adaptive_tris < report.all_sdf_tris,
            "expected fewer triangles: adaptive={} all_sdf={}",
            report.adaptive_tris,
            report.all_sdf_tris
        );
        Ok(())
    }
}
