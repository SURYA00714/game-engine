//! Fixed-size spatial chunking, strict state machine, and localized cave edits (Phase 3).
//!
//! Pure safe Rust (`unsafe_code = deny`). Each chunk tracks a monotonic `version`
//! incremented only when a rebuild is committed, preparing for Phase 4 physics sync.

use std::collections::{BTreeMap, BTreeSet};
use std::f32::consts::TAU;
use std::time::Instant;

use crate::cave::Vertex;

/// Maximum edit radius allowed in world units (bounds blast area per edit).
pub const MAX_EDIT_RADIUS: f32 = 16.0;
/// Halo padding added to edit AABB so seam normals/vertices near boundaries update together.
pub const BOUNDARY_HALO: f32 = 0.25;

/// Discrete 3D chunk coordinate on the fixed-size grid.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ChunkCoord {
    /// Grid X index.
    pub x: i32,
    /// Grid Y index.
    pub y: i32,
    /// Grid Z index.
    pub z: i32,
}

/// Converts a world-space coordinate to its enclosing chunk coordinate using floor division.
///
/// Always returns `None` if `chunk_size` is non-positive/non-finite or any component is non-finite.
pub fn world_to_chunk(pos: [f32; 3], chunk_size: f32) -> Option<ChunkCoord> {
    if !chunk_size.is_finite() || chunk_size <= 0.0 {
        return None;
    }
    if !pos.iter().all(|c| c.is_finite()) {
        return None;
    }
    let to_idx = |v: f32| -> Option<i32> {
        let q = (v / chunk_size).floor();
        if !q.is_finite() || q < (i32::MIN as f32) || q > (i32::MAX as f32) {
            return None;
        }
        Some(q as i32)
    };
    Some(ChunkCoord {
        x: to_idx(pos[0])?,
        y: to_idx(pos[1])?,
        z: to_idx(pos[2])?,
    })
}

/// Lifecycle state machine for a single spatial chunk.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChunkState {
    /// Up to date with all applied edits.
    Clean,
    /// Touched by at least one edit since last commit.
    Dirty,
    /// Scheduled in the rebuild queue.
    Queued,
    /// Actively regenerating mesh geometry.
    Rebuilding,
    /// New geometry built and version incremented; awaiting final mark-clean.
    Committed,
}

impl ChunkState {
    /// Attempts a legal state transition; returns `Err` on any illegal jump.
    pub fn transition(self, next: Self) -> Result<Self, String> {
        let allowed = matches!(
            (self, next),
            (Self::Clean, Self::Dirty)
                | (Self::Dirty, Self::Dirty)
                | (Self::Dirty, Self::Queued)
                | (Self::Queued, Self::Rebuilding)
                | (Self::Rebuilding, Self::Committed)
                | (Self::Committed, Self::Clean)
        );
        if allowed {
            Ok(next)
        } else {
            Err(format!(
                "illegal chunk state transition: {self:?} -> {next:?}"
            ))
        }
    }
}

/// Validated localized spherical carve/add edit in world space.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EditSphere {
    /// Center of the edit sphere in world space.
    pub center: [f32; 3],
    /// Positive radius in world units (bounded by `MAX_EDIT_RADIUS`).
    pub radius: f32,
    /// Radial displacement magnitude (positive = carve outward, negative = add rock inward).
    pub delta: f32,
}

impl EditSphere {
    /// Validates finite coordinates and bounded radius.
    pub fn new(center: [f32; 3], radius: f32, delta: f32) -> Result<Self, String> {
        if !center.iter().all(|c| c.is_finite()) {
            return Err(String::from("edit center must be finite"));
        }
        if !radius.is_finite() || radius <= 0.0 || radius > MAX_EDIT_RADIUS {
            return Err(format!(
                "edit radius must be in (0, {MAX_EDIT_RADIUS}], got {radius}"
            ));
        }
        if !delta.is_finite() {
            return Err(String::from("edit delta must be finite"));
        }
        Ok(Self {
            center,
            radius,
            delta,
        })
    }
}

/// Returns all chunk coordinates whose axis-aligned bounds intersect `edit` expanded by `halo`.
pub fn affected_chunks(
    edit: EditSphere,
    chunk_size: f32,
    halo: f32,
) -> Result<Vec<ChunkCoord>, String> {
    if !halo.is_finite() || halo < 0.0 {
        return Err(String::from("halo must be finite and non-negative"));
    }
    let reach = edit.radius + halo;
    let min_p = [
        edit.center[0] - reach,
        edit.center[1] - reach,
        edit.center[2] - reach,
    ];
    let max_p = [
        edit.center[0] + reach,
        edit.center[1] + reach,
        edit.center[2] + reach,
    ];
    let cmin =
        world_to_chunk(min_p, chunk_size).ok_or_else(|| String::from("invalid min chunk coord"))?;
    let cmax =
        world_to_chunk(max_p, chunk_size).ok_or_else(|| String::from("invalid max chunk coord"))?;

    let mut out = Vec::new();
    for x in cmin.x..=cmax.x {
        for y in cmin.y..=cmax.y {
            for z in cmin.z..=cmax.z {
                out.push(ChunkCoord { x, y, z });
            }
        }
    }
    Ok(out)
}

/// A single spatial chunk holding its own local mesh and committed revision counter.
#[derive(Debug, Clone)]
pub struct Chunk {
    /// Grid coordinate of this chunk.
    pub coord: ChunkCoord,
    /// Current state-machine stage.
    pub state: ChunkState,
    /// Monotonic revision incremented strictly on commit.
    pub version: u64,
    /// Local edits applied to this chunk.
    edits: Vec<EditSphere>,
    /// World-space vertices owned by this chunk.
    pub vertices: Vec<Vertex>,
    /// Local triangle indices into `self.vertices`.
    pub indices: Vec<u32>,
}

impl Chunk {
    fn new(coord: ChunkCoord) -> Self {
        Self {
            coord,
            state: ChunkState::Clean,
            version: 0,
            edits: Vec::new(),
            vertices: Vec::new(),
            indices: Vec::new(),
        }
    }

    fn mark_dirty(&mut self, edit: EditSphere) -> Result<(), String> {
        self.state = self.state.transition(ChunkState::Dirty)?;
        self.edits.push(edit);
        Ok(())
    }

    /// Rebuilds deterministic procedural surface samples inside this chunk.
    fn rebuild(&mut self, seed: u32, chunk_size: f32) -> Result<(), String> {
        self.state = self.state.transition(ChunkState::Rebuilding)?;

        let origin = [
            (self.coord.x as f32) * chunk_size,
            (self.coord.y as f32) * chunk_size,
            (self.coord.z as f32) * chunk_size,
        ];
        // Deterministic patch grid scaled to chunk size (keeps edits localized & fast).
        let steps = 16_u32;
        let stride = steps + 1;
        let mut vertices = Vec::with_capacity((stride * stride) as usize);
        let mut indices = Vec::with_capacity((steps * steps * 6) as usize);

        for iz in 0..=steps {
            let v = (iz as f32) / (steps as f32);
            let wz = origin[2] + v * chunk_size;
            for ix in 0..=steps {
                let u = (ix as f32) / (steps as f32);
                let wx = origin[0] + u * chunk_size;
                let seed_phase = (seed & 0xFFFF) as f32 * 0.001;
                let mut wy = origin[1]
                    + chunk_size * 0.5
                    + 0.45 * (wx * 0.55 + seed_phase).sin()
                    + 0.35 * (wz * 0.45 - seed_phase).cos()
                    + 0.15 * ((u + v) * TAU).sin();

                for edit in &self.edits {
                    let dx = wx - edit.center[0];
                    let dy = wy - edit.center[1];
                    let dz = wz - edit.center[2];
                    let dist = (dx * dx + dy * dy + dz * dz).sqrt();
                    if dist < edit.radius {
                        let falloff = 1.0 - (dist / edit.radius);
                        wy -= edit.delta * falloff * falloff;
                    }
                }

                let tone = 0.32 + 0.12 * (0.5 + 0.5 * (wx * 0.3 + wz * 0.25).sin());
                vertices.push(Vertex {
                    pos: [wx, wy, wz],
                    normal: [0.0, 1.0, 0.0],
                    color: [tone, tone * 0.88, tone * 0.78],
                });
            }
        }

        for iz in 0..steps {
            for ix in 0..steps {
                let a = iz * stride + ix;
                let b = a + 1;
                let c = a + stride + 1;
                let d = a + stride;
                indices.extend_from_slice(&[a, d, b, b, d, c]);
            }
        }

        self.vertices = vertices;
        self.indices = indices;
        self.version = self.version.saturating_add(1);
        self.state = self.state.transition(ChunkState::Committed)?;
        self.state = self.state.transition(ChunkState::Clean)?;
        Ok(())
    }
}

/// Summary statistics returned by `ChunkWorld::process_dirty_queue`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RebuildStats {
    /// Total chunks resident in the world.
    pub chunks_total: u64,
    /// Number of chunks actually rebuilt.
    pub chunks_rebuilt: u64,
    /// Total vertices regenerated across rebuilt chunks.
    pub vertices_rebuilt: u64,
    /// Total triangles regenerated across rebuilt chunks.
    pub triangles_rebuilt: u64,
    /// Wall-clock latency (ms) from queue submission to final commit.
    pub latency_ms: f64,
}

/// Fixed-size chunked world managing localized edits and rebuild queues.
#[derive(Debug, Clone)]
pub struct ChunkWorld {
    seed: u32,
    chunk_size: f32,
    chunks: BTreeMap<ChunkCoord, Chunk>,
    dirty_queue: BTreeSet<ChunkCoord>,
}

impl ChunkWorld {
    /// Creates a deterministic rectangular grid of chunks covering `[0..nx, 0..ny, 0..nz]`.
    pub fn new(seed: u32, chunk_size: f32, dims: [i32; 3]) -> Result<Self, String> {
        if !chunk_size.is_finite() || chunk_size <= 0.0 {
            return Err(String::from("chunk_size must be finite and positive"));
        }
        if dims.iter().any(|&d| d <= 0 || d > 64) {
            return Err(String::from("chunk grid dims must be in 1..=64"));
        }
        let mut chunks = BTreeMap::new();
        for x in 0..dims[0] {
            for y in 0..dims[1] {
                for z in 0..dims[2] {
                    let coord = ChunkCoord { x, y, z };
                    let mut chunk = Chunk::new(coord);
                    chunk.state = chunk.state.transition(ChunkState::Dirty)?;
                    chunk.state = chunk.state.transition(ChunkState::Queued)?;
                    chunk.rebuild(seed, chunk_size)?;
                    chunks.insert(coord, chunk);
                }
            }
        }
        Ok(Self {
            seed,
            chunk_size,
            chunks,
            dirty_queue: BTreeSet::new(),
        })
    }

    /// Returns the number of chunks in the world.
    pub fn chunk_count(&self) -> usize {
        self.chunks.len()
    }

    /// Returns the number of chunks currently waiting in the dirty queue.
    pub fn dirty_queue_len(&self) -> usize {
        self.dirty_queue.len()
    }

    /// Applies a localized edit, marking only intersecting resident chunks `Dirty`.
    /// Returns the exact list of affected resident chunk coordinates.
    pub fn apply_edit(&mut self, edit: EditSphere) -> Result<Vec<ChunkCoord>, String> {
        let coords = affected_chunks(edit, self.chunk_size, BOUNDARY_HALO)?;
        let mut touched = Vec::new();
        for coord in coords {
            if let Some(chunk) = self.chunks.get_mut(&coord) {
                chunk.mark_dirty(edit)?;
                self.dirty_queue.insert(coord);
                touched.push(coord);
            }
        }
        Ok(touched)
    }

    /// Transitions queued dirty chunks through `Queued -> Rebuilding -> Committed -> Clean`.
    pub fn process_dirty_queue(&mut self) -> Result<RebuildStats, String> {
        let start = Instant::now();
        let pending: Vec<ChunkCoord> = self.dirty_queue.iter().copied().collect();
        self.dirty_queue.clear();

        for coord in &pending {
            if let Some(chunk) = self.chunks.get_mut(coord) {
                chunk.state = chunk.state.transition(ChunkState::Queued)?;
            }
        }

        let mut vertices_rebuilt = 0_u64;
        let mut triangles_rebuilt = 0_u64;
        let mut rebuilt = 0_u64;
        for coord in pending {
            if let Some(chunk) = self.chunks.get_mut(&coord) {
                chunk.rebuild(self.seed, self.chunk_size)?;
                vertices_rebuilt += chunk.vertices.len() as u64;
                triangles_rebuilt += (chunk.indices.len() / 3) as u64;
                rebuilt += 1;
            }
        }

        Ok(RebuildStats {
            chunks_total: self.chunks.len() as u64,
            chunks_rebuilt: rebuilt,
            vertices_rebuilt,
            triangles_rebuilt,
            latency_ms: start.elapsed().as_secs_f64() * 1_000.0,
        })
    }

    /// Rebuilds every chunk unconditionally to serve as a full-world comparison baseline.
    pub fn rebuild_all_baseline(&mut self) -> Result<RebuildStats, String> {
        let start = Instant::now();
        let mut vertices_rebuilt = 0_u64;
        let mut triangles_rebuilt = 0_u64;
        for chunk in self.chunks.values_mut() {
            chunk.state = chunk.state.transition(ChunkState::Dirty)?;
            chunk.state = chunk.state.transition(ChunkState::Queued)?;
            chunk.rebuild(self.seed, self.chunk_size)?;
            vertices_rebuilt += chunk.vertices.len() as u64;
            triangles_rebuilt += (chunk.indices.len() / 3) as u64;
        }
        Ok(RebuildStats {
            chunks_total: self.chunks.len() as u64,
            chunks_rebuilt: self.chunks.len() as u64,
            vertices_rebuilt,
            triangles_rebuilt,
            latency_ms: start.elapsed().as_secs_f64() * 1_000.0,
        })
    }

    /// Iterates over all resident chunks in deterministic coordinate order.
    pub fn iter_chunks(&self) -> impl Iterator<Item = &Chunk> {
        self.chunks.values()
    }

    /// Returns the committed version counter for `coord`, if resident.
    #[cfg(test)]
    pub fn chunk_version(&self, coord: ChunkCoord) -> Option<u64> {
        self.chunks.get(&coord).map(|c| c.version)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn world_to_chunk_handles_positive_negative_and_boundaries() {
        assert_eq!(
            world_to_chunk([0.0, 0.0, 0.0], 8.0),
            Some(ChunkCoord { x: 0, y: 0, z: 0 })
        );
        assert_eq!(
            world_to_chunk([7.99, 8.0, 16.0], 8.0),
            Some(ChunkCoord { x: 0, y: 1, z: 2 })
        );
        assert_eq!(
            world_to_chunk([-0.01, -8.0, -8.01], 8.0),
            Some(ChunkCoord {
                x: -1,
                y: -1,
                z: -2
            })
        );
        assert_eq!(world_to_chunk([f32::NAN, 0.0, 0.0], 8.0), None);
        assert_eq!(world_to_chunk([0.0, 0.0, 0.0], 0.0), None);
    }

    #[test]
    fn state_machine_enforces_legal_transitions() {
        assert_eq!(
            ChunkState::Clean.transition(ChunkState::Dirty),
            Ok(ChunkState::Dirty)
        );
        assert_eq!(
            ChunkState::Dirty.transition(ChunkState::Queued),
            Ok(ChunkState::Queued)
        );
        assert_eq!(
            ChunkState::Queued.transition(ChunkState::Rebuilding),
            Ok(ChunkState::Rebuilding)
        );
        assert_eq!(
            ChunkState::Rebuilding.transition(ChunkState::Committed),
            Ok(ChunkState::Committed)
        );
        assert_eq!(
            ChunkState::Committed.transition(ChunkState::Clean),
            Ok(ChunkState::Clean)
        );
        assert!(ChunkState::Clean.transition(ChunkState::Committed).is_err());
        assert!(ChunkState::Queued.transition(ChunkState::Clean).is_err());
    }

    #[test]
    fn boundary_tests_center_face_edge_and_corner() -> Result<(), String> {
        let s = 8.0_f32;
        let mut world = ChunkWorld::new(7, s, [4, 4, 4])?;

        // Center of chunk (1,1,1): touches strictly 1 chunk.
        let center_edit = EditSphere::new([12.0, 12.0, 12.0], 0.5, 0.4)?;
        assert_eq!(world.apply_edit(center_edit)?.len(), 1);
        world.process_dirty_queue()?;

        // Face between (1,1,1) and (2,1,1): touches strictly 2 chunks.
        let face_edit = EditSphere::new([16.0, 12.0, 12.0], 0.5, 0.4)?;
        assert_eq!(world.apply_edit(face_edit)?.len(), 2);
        world.process_dirty_queue()?;

        // Edge shared by 4 chunks around x=16, y=16.
        let edge_edit = EditSphere::new([16.0, 16.0, 12.0], 0.5, 0.4)?;
        assert_eq!(world.apply_edit(edge_edit)?.len(), 4);
        world.process_dirty_queue()?;

        // Corner shared by 8 chunks at (16, 16, 16).
        let corner_edit = EditSphere::new([16.0, 16.0, 16.0], 0.5, 0.4)?;
        assert_eq!(world.apply_edit(corner_edit)?.len(), 8);
        let stats = world.process_dirty_queue()?;
        assert_eq!(stats.chunks_rebuilt, 8);
        assert_eq!(stats.chunks_total, 64);

        // Far corner chunk (3,3,3) must remain untouched at initial version 1.
        assert_eq!(
            world.chunk_version(ChunkCoord { x: 3, y: 3, z: 3 }),
            Some(1)
        );
        assert_eq!(
            world.chunk_version(ChunkCoord { x: 1, y: 1, z: 1 }),
            Some(5)
        );
        Ok(())
    }

    #[test]
    fn edit_validation_rejects_bad_inputs() {
        assert!(EditSphere::new([f32::INFINITY, 0.0, 0.0], 1.0, 0.5).is_err());
        assert!(EditSphere::new([0.0, 0.0, 0.0], 0.0, 0.5).is_err());
        assert!(EditSphere::new([0.0, 0.0, 0.0], 99.0, 0.5).is_err());
        assert!(EditSphere::new([0.0, 0.0, 0.0], 1.0, f32::NAN).is_err());
    }
}
