//! Rapier3D collision world synchronized to committed chunk versions (Phase 4).
//!
//! Pure safe Rust (`unsafe_code = deny`). Single primary physics integration
//! (no parallel Bullet maintenance). Colliders are rebuilt strictly when
//! `chunk.version` advances past the last synced collider revision.

use std::collections::{BTreeMap, BTreeSet};
use std::time::Instant;

use rapier3d::prelude::*;

use crate::chunk::{Chunk, ChunkCoord, ChunkWorld};

/// Summary metrics returned by `PhysicsWorld::sync_from_world`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PhysicsSyncStats {
    /// Total active chunk colliders in the physics world.
    pub colliders_total: u64,
    /// Number of chunk colliders newly built or replaced during this sync.
    pub colliders_rebuilt: u64,
    /// Wall-clock duration (ms) spent building colliders and updating the query pipeline.
    pub sync_ms: f64,
}

struct SyncedCollider {
    handle: ColliderHandle,
    version: u64,
}

/// Manages Rapier3D static trimesh colliders synchronized with a `ChunkWorld`.
pub struct PhysicsWorld {
    rigid_bodies: RigidBodySet,
    colliders: ColliderSet,
    query_pipeline: QueryPipeline,
    island_manager: IslandManager,
    synced: BTreeMap<ChunkCoord, SyncedCollider>,
}

impl Default for PhysicsWorld {
    fn default() -> Self {
        Self::new()
    }
}

impl PhysicsWorld {
    /// Creates an empty physics world ready to synchronize with a `ChunkWorld`.
    pub fn new() -> Self {
        Self {
            rigid_bodies: RigidBodySet::new(),
            colliders: ColliderSet::new(),
            query_pipeline: QueryPipeline::new(),
            island_manager: IslandManager::new(),
            synced: BTreeMap::new(),
        }
    }

    fn build_trimesh_collider(chunk: &Chunk) -> Result<Collider, String> {
        if chunk.vertices.is_empty() || chunk.indices.len() < 3 {
            return Err(format!("chunk {:?} has insufficient geometry", chunk.coord));
        }
        let points: Vec<Point<f32>> = chunk
            .vertices
            .iter()
            .map(|v| point![v.pos[0], v.pos[1], v.pos[2]])
            .collect();
        let tris: Vec<[u32; 3]> = chunk.indices.as_chunks::<3>().0.to_vec();
        Ok(ColliderBuilder::trimesh(points, tris).build())
    }

    /// Synchronizes colliders strictly for chunks whose committed `version` has changed.
    pub fn sync_from_world(&mut self, world: &ChunkWorld) -> Result<PhysicsSyncStats, String> {
        let start = Instant::now();
        let mut rebuilt = 0_u64;
        let mut resident = BTreeSet::new();

        for chunk in world.iter_chunks() {
            resident.insert(chunk.coord);
            let needs_update = self
                .synced
                .get(&chunk.coord)
                .is_none_or(|entry| chunk.version > entry.version);
            if !needs_update {
                continue;
            }

            let collider = Self::build_trimesh_collider(chunk)?;
            if let Some(old) = self.synced.remove(&chunk.coord) {
                self.colliders.remove(
                    old.handle,
                    &mut self.island_manager,
                    &mut self.rigid_bodies,
                    true,
                );
            }
            let handle = self.colliders.insert(collider);
            self.synced.insert(
                chunk.coord,
                SyncedCollider {
                    handle,
                    version: chunk.version,
                },
            );
            rebuilt += 1;
        }

        // Remove colliders whose chunks are no longer resident.
        let stale: Vec<ChunkCoord> = self
            .synced
            .keys()
            .copied()
            .filter(|c| !resident.contains(c))
            .collect();
        let mut removed = 0_u64;
        for coord in stale {
            if let Some(old) = self.synced.remove(&coord) {
                self.colliders.remove(
                    old.handle,
                    &mut self.island_manager,
                    &mut self.rigid_bodies,
                    true,
                );
                removed += 1;
            }
        }

        if rebuilt > 0 || removed > 0 {
            self.query_pipeline.update(&self.colliders);
        }

        Ok(PhysicsSyncStats {
            colliders_total: self.synced.len() as u64,
            colliders_rebuilt: rebuilt,
            sync_ms: start.elapsed().as_secs_f64() * 1_000.0,
        })
    }

    /// Casts a ray against committed chunk colliders and returns `(hit_point, toi)`.
    pub fn cast_ray(
        &self,
        origin: [f32; 3],
        dir: [f32; 3],
        max_toi: f32,
    ) -> Option<([f32; 3], f32)> {
        let ray = Ray::new(
            point![origin[0], origin[1], origin[2]],
            vector![dir[0], dir[1], dir[2]],
        );
        let (_handle, toi) = self.query_pipeline.cast_ray(
            &self.rigid_bodies,
            &self.colliders,
            &ray,
            max_toi,
            true,
            QueryFilter::default(),
        )?;
        let hit = ray.point_at(toi);
        Some(([hit.x, hit.y, hit.z], toi))
    }

    /// Returns the synced collider version for `coord`, if present.
    #[cfg(test)]
    pub fn synced_version(&self, coord: ChunkCoord) -> Option<u64> {
        self.synced.get(&coord).map(|s| s.version)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chunk::EditSphere;

    #[test]
    fn sync_updates_only_changed_chunks_and_matches_edit_raycast() -> Result<(), String> {
        let mut world = ChunkWorld::new(42, 8.0, [2, 2, 2])?;
        let mut physics = PhysicsWorld::new();

        // Initial sync builds all 8 colliders.
        let init = physics.sync_from_world(&world)?;
        assert_eq!(init.colliders_total, 8);
        assert_eq!(init.colliders_rebuilt, 8);

        // No-op re-sync must rebuild 0 colliders.
        let noop = physics.sync_from_world(&world)?;
        assert_eq!(noop.colliders_rebuilt, 0);

        // Raycast straight down from y=20 hits the top layer chunk (0, 1, 0) first.
        let before = physics
            .cast_ray([4.0, 20.0, 4.0], [0.0, -1.0, 0.0], 50.0)
            .ok_or_else(|| String::from("expected ray hit before carve"))?;

        // Carve downward (positive delta lowers surface y in chunk.rs).
        let carve = EditSphere::new([4.0, before.0[1], 4.0], 1.5, 1.2)?;
        let touched = world.apply_edit(carve)?;
        assert_eq!(touched, vec![ChunkCoord { x: 0, y: 1, z: 0 }]);
        world.process_dirty_queue()?;

        let after_sync = physics.sync_from_world(&world)?;
        assert_eq!(after_sync.colliders_rebuilt, 1);
        assert_eq!(
            physics.synced_version(ChunkCoord { x: 0, y: 1, z: 0 }),
            world.chunk_version(ChunkCoord { x: 0, y: 1, z: 0 })
        );
        // Untouched chunk stays at version 1.
        assert_eq!(
            physics.synced_version(ChunkCoord { x: 1, y: 0, z: 1 }),
            Some(1)
        );

        let after = physics
            .cast_ray([4.0, 20.0, 4.0], [0.0, -1.0, 0.0], 50.0)
            .ok_or_else(|| String::from("expected ray hit after carve"))?;
        assert!(
            after.0[1] < before.0[1] - 0.5,
            "expected carved surface lower: before={} after={}",
            before.0[1],
            after.0[1]
        );
        Ok(())
    }
}
