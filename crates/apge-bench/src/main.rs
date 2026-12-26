//! APGE benchmark runner binary (`apge-bench`).
//!
//! Runs a single, isolated benchmark case specified via `--case` and emits
//! one strict JSON line to stdout for consumption by `benchmarks/run_benchmark.py`.

mod adaptive;
mod cave;
mod chunk;
mod physics;
mod safety;
mod sdf;
mod vulkan;

use std::env;
use std::fs;
use std::io::{self, Write};
use std::path::PathBuf;
use std::process::ExitCode;
use std::thread;
use std::time::{Duration, Instant};

const MAX_DURATION_MS: u64 = 5_000;
const MAX_FRAMES: u64 = 1_000;
const DEFAULT_WIDTH: u32 = 1280;
const DEFAULT_HEIGHT: u32 = 720;
const CAVE_SEED: u32 = 20_261_226;

/// Supported benchmark cases.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum BenchCase {
    /// Trivial sleep-only baseline verifying end-to-end harness plumbing.
    Null,
    /// Deterministic headless Vulkan cave mesh baseline (Phase 2).
    CaveBaseline,
    /// Fixed-size spatial chunking and localized edit latency benchmark (Phase 3).
    ChunkEdit,
    /// Rapier3D per-chunk trimesh collision sync and raycast benchmark (Phase 4).
    PhysicsSync,
    /// Resource-budget stress test verifying queue shedding and recovery (Phase 5).
    SafetyStress,
    /// Small-scope analytic SDF carve and Marching Tetrahedra experiment (Phase 6).
    SdfExperiment,
    /// Mixed-workload adaptive Mesh+SDF policy vs all-SDF baseline (Phase 8).
    AdaptivePolicy,
    /// Deliberate non-zero exit used by harness tests to prove crash preservation.
    SelfCrash,
    /// Deliberate sleep exceeding harness timeout to prove timeout enforcement.
    SelfTimeout,
}

impl BenchCase {
    fn parse(raw: &str) -> Result<Self, String> {
        match raw {
            "null" => Ok(Self::Null),
            "cave_baseline" => Ok(Self::CaveBaseline),
            "chunk_edit" => Ok(Self::ChunkEdit),
            "physics_sync" => Ok(Self::PhysicsSync),
            "safety_stress" => Ok(Self::SafetyStress),
            "sdf_experiment" => Ok(Self::SdfExperiment),
            "adaptive_policy" => Ok(Self::AdaptivePolicy),
            "self_crash" => Ok(Self::SelfCrash),
            "self_timeout" => Ok(Self::SelfTimeout),
            _ => Err(format!("unknown benchmark case: {raw}")),
        }
    }

    const fn as_str(self) -> &'static str {
        match self {
            Self::Null => "null",
            Self::CaveBaseline => "cave_baseline",
            Self::ChunkEdit => "chunk_edit",
            Self::PhysicsSync => "physics_sync",
            Self::SafetyStress => "safety_stress",
            Self::SdfExperiment => "sdf_experiment",
            Self::AdaptivePolicy => "adaptive_policy",
            Self::SelfCrash => "self_crash",
            Self::SelfTimeout => "self_timeout",
        }
    }
}

/// Validated CLI arguments.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Config {
    case: BenchCase,
    duration_ms: u64,
    frames: u64,
    save_preview: Option<PathBuf>,
    show_stats: bool,
}

impl Config {
    fn parse<I>(args: I) -> Result<Self, String>
    where
        I: IntoIterator<Item = String>,
    {
        let mut iter = args.into_iter();
        let mut case: Option<BenchCase> = None;
        let mut duration_ms: u64 = 10;
        let mut frames: u64 = 30;
        let mut save_preview: Option<PathBuf> = None;
        let mut show_stats = false;

        while let Some(flag) = iter.next() {
            match flag.as_str() {
                "--case" => {
                    let val = iter
                        .next()
                        .ok_or_else(|| String::from("--case requires a value"))?;
                    case = Some(BenchCase::parse(&val)?);
                }
                "--duration-ms" => {
                    let val = iter
                        .next()
                        .ok_or_else(|| String::from("--duration-ms requires a value"))?;
                    let parsed = val
                        .parse::<u64>()
                        .map_err(|_| format!("invalid --duration-ms value: {val}"))?;
                    if parsed > MAX_DURATION_MS {
                        return Err(format!(
                            "--duration-ms exceeds max bound ({MAX_DURATION_MS})"
                        ));
                    }
                    duration_ms = parsed;
                }
                "--frames" => {
                    let val = iter
                        .next()
                        .ok_or_else(|| String::from("--frames requires a value"))?;
                    let parsed = val
                        .parse::<u64>()
                        .map_err(|_| format!("invalid --frames value: {val}"))?;
                    if parsed == 0 || parsed > MAX_FRAMES {
                        return Err(format!("--frames must be between 1 and {MAX_FRAMES}"));
                    }
                    frames = parsed;
                }
                "--save-preview" => {
                    let val = iter
                        .next()
                        .ok_or_else(|| String::from("--save-preview requires a path"))?;
                    if val.is_empty() || val.contains('\0') {
                        return Err(String::from("invalid --save-preview path"));
                    }
                    save_preview = Some(PathBuf::from(val));
                }
                "--stats" => {
                    show_stats = true;
                }
                "--list-cases" => {
                    return Err(String::from("__LIST_CASES__"));
                }
                other => return Err(format!("unexpected argument: {other}")),
            }
        }

        let case = case.ok_or_else(|| String::from("missing required flag: --case"))?;
        Ok(Self {
            case,
            duration_ms,
            frames,
            save_preview,
            show_stats,
        })
    }
}

/// Measured output of a single benchmark run.
#[derive(Debug, Clone, PartialEq)]
struct BenchMetrics {
    case: BenchCase,
    wall_ms: f64,
    gpu_ms_avg: f64,
    rss_kb: u64,
    frames: u64,
    vertices: u64,
    triangles: u64,
    validation_errors: u64,
    validation_warnings: u64,
    device_name: String,
}

impl BenchMetrics {
    fn to_json_line(&self) -> String {
        let escaped_dev = self.device_name.replace('\\', "\\\\").replace('"', "\\\"");
        format!(
            "{{\"case\":\"{}\",\"wall_ms\":{:.3},\"gpu_ms_avg\":{:.3},\"rss_kb\":{},\"frames\":{},\"vertices\":{},\"triangles\":{},\"validation_errors\":{},\"device_name\":\"{}\"}}",
            self.case.as_str(),
            self.wall_ms,
            self.gpu_ms_avg,
            self.rss_kb,
            self.frames,
            self.vertices,
            self.triangles,
            self.validation_errors,
            escaped_dev
        )
    }

    fn format_stats(&self) -> String {
        format!(
            "case={} device=\"{}\" frames={} wall_ms={:.3} gpu_ms_avg={:.3} rss_kb={} verts={} tris={} val_errors={} val_warnings={}",
            self.case.as_str(),
            self.device_name,
            self.frames,
            self.wall_ms,
            self.gpu_ms_avg,
            self.rss_kb,
            self.vertices,
            self.triangles,
            self.validation_errors,
            self.validation_warnings
        )
    }
}

/// Reads `VmRSS` in KiB from `/proc/self/status` on Linux.
/// Returns `0` if unavailable (e.g. restricted `/proc`).
fn read_rss_kb() -> u64 {
    let Ok(contents) = fs::read_to_string("/proc/self/status") else {
        return 0;
    };
    parse_vm_rss_kb(&contents).unwrap_or(0)
}

fn parse_vm_rss_kb(status_text: &str) -> Option<u64> {
    for line in status_text.lines() {
        if let Some(rest) = line.strip_prefix("VmRSS:") {
            return rest.split_whitespace().next()?.parse::<u64>().ok();
        }
    }
    None
}

fn run_case(cfg: &Config) -> Result<BenchMetrics, String> {
    match cfg.case {
        BenchCase::Null => {
            let start = Instant::now();
            thread::sleep(Duration::from_millis(cfg.duration_ms));
            let wall_ms = start.elapsed().as_secs_f64() * 1_000.0;
            Ok(BenchMetrics {
                case: BenchCase::Null,
                wall_ms,
                gpu_ms_avg: 0.0,
                rss_kb: read_rss_kb(),
                frames: 0,
                vertices: 0,
                triangles: 0,
                validation_errors: 0,
                validation_warnings: 0,
                device_name: String::from("none"),
            })
        }
        BenchCase::CaveBaseline => {
            let mesh = cave::generate_cave_mesh(CAVE_SEED, 96, 48);
            let report = vulkan::run_cave_baseline(
                &mesh,
                DEFAULT_WIDTH,
                DEFAULT_HEIGHT,
                cfg.frames,
                cfg.save_preview.as_deref(),
            )?;
            Ok(BenchMetrics {
                case: BenchCase::CaveBaseline,
                wall_ms: report.cpu_ms_avg,
                gpu_ms_avg: report.gpu_ms_avg,
                rss_kb: read_rss_kb(),
                frames: report.frames,
                vertices: report.vertices,
                triangles: report.triangles,
                validation_errors: report.validation_errors,
                validation_warnings: report.validation_warnings,
                device_name: report.device_name,
            })
        }
        BenchCase::ChunkEdit => {
            let chunk_size = 8.0_f32;
            let mut world = chunk::ChunkWorld::new(CAVE_SEED, chunk_size, [4, 4, 4])?;
            let edits = [
                chunk::EditSphere::new([12.0, 12.0, 12.0], 0.5, 0.4)?, // center (1 chunk)
                chunk::EditSphere::new([16.0, 12.0, 12.0], 0.5, 0.4)?, // face (2 chunks)
                chunk::EditSphere::new([16.0, 16.0, 12.0], 0.5, 0.4)?, // edge (4 chunks)
                chunk::EditSphere::new([16.0, 16.0, 16.0], 0.5, 0.4)?, // corner (8 chunks)
            ];
            let mut total_latency_ms = 0.0_f64;
            let mut total_rebuilt_chunks = 0_u64;
            let mut last_rebuilt_verts = 0_u64;
            let mut last_rebuilt_tris = 0_u64;
            for edit in edits {
                world.apply_edit(edit)?;
                let stats = world.process_dirty_queue()?;
                total_latency_ms += stats.latency_ms;
                total_rebuilt_chunks += stats.chunks_rebuilt;
                last_rebuilt_verts += stats.vertices_rebuilt;
                last_rebuilt_tris += stats.triangles_rebuilt;
            }
            let full = world.rebuild_all_baseline()?;
            if cfg.show_stats {
                let mut stderr = io::stderr().lock();
                write_line(
                    &mut stderr,
                    &format!(
                        "chunk_edit: chunks_total={} localized_rebuilt={} localized_ms={:.3} full_world_ms={:.3} speedup={:.1}x",
                        world.chunk_count(),
                        total_rebuilt_chunks,
                        total_latency_ms,
                        full.latency_ms,
                        if total_latency_ms > 0.0 {
                            (full.latency_ms * edits.len() as f64) / total_latency_ms
                        } else {
                            0.0
                        }
                    ),
                );
            }
            Ok(BenchMetrics {
                case: BenchCase::ChunkEdit,
                wall_ms: total_latency_ms / (edits.len() as f64),
                gpu_ms_avg: 0.0,
                rss_kb: read_rss_kb(),
                frames: total_rebuilt_chunks,
                vertices: last_rebuilt_verts,
                triangles: last_rebuilt_tris,
                validation_errors: 0,
                validation_warnings: 0,
                device_name: String::from("cpu-chunk-grid"),
            })
        }
        BenchCase::PhysicsSync => {
            let mut world = chunk::ChunkWorld::new(CAVE_SEED, 8.0, [4, 4, 4])?;
            let mut physics = physics::PhysicsWorld::new();
            let init_sync = physics.sync_from_world(&world)?;

            let edit = chunk::EditSphere::new([12.0, 12.0, 12.0], 1.5, 1.0)?;
            world.apply_edit(edit)?;
            let mesh_stats = world.process_dirty_queue()?;
            let edit_sync = physics.sync_from_world(&world)?;

            let ray_hit = physics
                .cast_ray([12.0, 30.0, 12.0], [0.0, -1.0, 0.0], 60.0)
                .ok_or_else(|| String::from("physics_sync verification ray missed"))?;

            if cfg.show_stats {
                let mut stderr = io::stderr().lock();
                write_line(
                    &mut stderr,
                    &format!(
                        "physics_sync: init_colliders={} init_ms={:.3} mesh_edit_ms={:.3} sync_rebuilt={} sync_ms={:.3} ray_y={:.3}",
                        init_sync.colliders_total,
                        init_sync.sync_ms,
                        mesh_stats.latency_ms,
                        edit_sync.colliders_rebuilt,
                        edit_sync.sync_ms,
                        ray_hit.0[1]
                    ),
                );
            }
            Ok(BenchMetrics {
                case: BenchCase::PhysicsSync,
                wall_ms: edit_sync.sync_ms,
                gpu_ms_avg: 0.0,
                rss_kb: read_rss_kb(),
                frames: edit_sync.colliders_rebuilt,
                vertices: mesh_stats.vertices_rebuilt,
                triangles: mesh_stats.triangles_rebuilt,
                validation_errors: 0,
                validation_warnings: 0,
                device_name: String::from("rapier3d-trimesh"),
            })
        }
        BenchCase::SafetyStress => {
            let policy = safety::BudgetPolicy {
                max_rss_kb: 256 * 1024,
                max_queue_depth: 16,
                max_rebuilds_per_tick: 8,
                max_active_chunks: 128,
            };
            let mut guard = safety::SafetyGuard::new(policy)?;
            let mut world = chunk::ChunkWorld::new(CAVE_SEED, 8.0, [4, 4, 4])?;
            let start = Instant::now();
            let mut admitted = 0_u64;
            let total_flood = 200_u32;

            for i in 0..total_flood {
                let x = ((i % 4) as f32) * 8.0 + 4.0;
                let y = (((i / 4) % 4) as f32) * 8.0 + 4.0;
                let z = (((i / 16) % 4) as f32) * 8.0 + 4.0;
                let rss = read_rss_kb();
                if guard
                    .admit_edit(world.dirty_queue_len(), world.chunk_count(), rss)
                    .is_err()
                {
                    continue;
                }
                let edit = chunk::EditSphere::new([x, y, z], 0.5, 0.25)?;
                world.apply_edit(edit)?;
                admitted += 1;
            }
            let capped_budget = guard.clamp_rebuilds(world.dirty_queue_len());
            let stats = world.process_dirty_queue()?;
            let wall_ms = start.elapsed().as_secs_f64() * 1_000.0;
            let rss_kb = read_rss_kb();
            guard
                .check_rss(rss_kb)
                .map_err(|rep| format!("{}: {}", rep.stage, rep.reason))?;

            if cfg.show_stats {
                let mut stderr = io::stderr().lock();
                write_line(
                    &mut stderr,
                    &format!(
                        "safety_stress: flood={} admitted={} shed={} halts={} capped_tick={} rebuilt={} rss_kb={} wall_ms={:.3}",
                        total_flood,
                        admitted,
                        guard.shed_count(),
                        guard.halt_count(),
                        capped_budget,
                        stats.chunks_rebuilt,
                        rss_kb,
                        wall_ms
                    ),
                );
            }
            Ok(BenchMetrics {
                case: BenchCase::SafetyStress,
                wall_ms,
                gpu_ms_avg: 0.0,
                rss_kb,
                frames: guard.shed_count(),
                vertices: stats.vertices_rebuilt,
                triangles: stats.triangles_rebuilt,
                validation_errors: 0,
                validation_warnings: 0,
                device_name: String::from("budget-guard"),
            })
        }
        BenchCase::SdfExperiment => {
            let carve = sdf::SdfCarve {
                center: [0.0, 0.3, 0.0],
                radius: 2.0,
            };
            let (mesh, stats) = sdf::extract_sdf_chunk(24, 8.0, Some(carve))?;
            let (gpu_ms_avg, val_errors, val_warnings, device_name) =
                if let Some(preview) = cfg.save_preview.as_deref() {
                    let cam = vulkan::CameraView {
                        eye: [5.2, 3.8, 5.6],
                        target: [0.0, -0.4, 0.0],
                    };
                    let report = vulkan::run_mesh_baseline(
                        &mesh,
                        DEFAULT_WIDTH,
                        DEFAULT_HEIGHT,
                        1,
                        Some(cam),
                        Some(preview),
                    )?;
                    (
                        report.gpu_ms_avg,
                        report.validation_errors,
                        report.validation_warnings,
                        report.device_name,
                    )
                } else {
                    (0.0, 0, 0, String::from("cpu-sdf-mt"))
                };

            if cfg.show_stats {
                let mut stderr = io::stderr().lock();
                write_line(
                    &mut stderr,
                    &format!(
                        "sdf_experiment: samples={} eval_ms={:.3} extract_ms={:.3} total_ms={:.3} verts={} tris={} gpu_ms={:.3}",
                        stats.samples,
                        stats.eval_ms,
                        stats.extract_ms,
                        stats.total_ms,
                        stats.vertices,
                        stats.triangles,
                        gpu_ms_avg
                    ),
                );
            }
            Ok(BenchMetrics {
                case: BenchCase::SdfExperiment,
                wall_ms: stats.total_ms,
                gpu_ms_avg,
                rss_kb: read_rss_kb(),
                frames: 1,
                vertices: stats.vertices,
                triangles: stats.triangles,
                validation_errors: val_errors,
                validation_warnings: val_warnings,
                device_name,
            })
        }
        BenchCase::AdaptivePolicy => {
            let report =
                adaptive::run_mixed_workload(CAVE_SEED, adaptive::AdaptivePolicy::default())?;
            let speedup = if report.adaptive_ms > 0.0 {
                report.all_sdf_ms / report.adaptive_ms
            } else {
                0.0
            };
            if cfg.show_stats {
                let mut stderr = io::stderr().lock();
                write_line(
                    &mut stderr,
                    &format!(
                        "adaptive_policy: chunks={} mesh={} sdf={} all_sdf_ms={:.3} adaptive_ms={:.3} speedup={:.2}x all_sdf_tris={} adaptive_tris={}",
                        report.total_chunks,
                        report.mesh_chunks,
                        report.sdf_chunks,
                        report.all_sdf_ms,
                        report.adaptive_ms,
                        speedup,
                        report.all_sdf_tris,
                        report.adaptive_tris
                    ),
                );
            }
            Ok(BenchMetrics {
                case: BenchCase::AdaptivePolicy,
                wall_ms: report.adaptive_ms,
                gpu_ms_avg: 0.0,
                rss_kb: read_rss_kb(),
                frames: report.sdf_chunks,
                vertices: report.all_sdf_tris,
                triangles: report.adaptive_tris,
                validation_errors: 0,
                validation_warnings: 0,
                device_name: String::from("adaptive-mesh-sdf"),
            })
        }
        BenchCase::SelfCrash => Err(String::from("deliberate self_crash exit")),
        BenchCase::SelfTimeout => {
            thread::sleep(Duration::from_secs(30));
            Err(String::from("self_timeout unexpectedly completed"))
        }
    }
}

fn write_line(stream: &mut impl Write, line: &str) {
    let _ = writeln!(stream, "{line}");
}

fn main() -> ExitCode {
    let cfg = match Config::parse(env::args().skip(1)) {
        Ok(cfg) => cfg,
        Err(msg) if msg == "__LIST_CASES__" => {
            let mut out = io::stdout().lock();
            for name in [
                "null",
                "cave_baseline",
                "chunk_edit",
                "physics_sync",
                "safety_stress",
                "sdf_experiment",
                "adaptive_policy",
                "self_crash",
                "self_timeout",
            ] {
                write_line(&mut out, name);
            }
            return ExitCode::SUCCESS;
        }
        Err(err) => {
            let mut stderr = io::stderr().lock();
            write_line(&mut stderr, &format!("error: {err}"));
            return ExitCode::from(2);
        }
    };

    match run_case(&cfg) {
        Ok(metrics) => {
            if cfg.show_stats {
                let mut stderr = io::stderr().lock();
                write_line(&mut stderr, &metrics.format_stats());
            }
            let mut out = io::stdout().lock();
            if writeln!(out, "{}", metrics.to_json_line()).is_err() {
                return ExitCode::from(1);
            }
            ExitCode::SUCCESS
        }
        Err(err) => {
            let mut stderr = io::stderr().lock();
            write_line(&mut stderr, &format!("error: {err}"));
            ExitCode::from(1)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_valid_null_config() {
        let cfg = Config::parse([
            String::from("--case"),
            String::from("null"),
            String::from("--duration-ms"),
            String::from("25"),
        ]);
        assert_eq!(
            cfg,
            Ok(Config {
                case: BenchCase::Null,
                duration_ms: 25,
                frames: 30,
                save_preview: None,
                show_stats: false,
            })
        );
    }

    #[test]
    fn parse_rejects_unknown_case() {
        let cfg = Config::parse([String::from("--case"), String::from("rm -rf /")]);
        assert!(cfg.is_err());
    }

    #[test]
    fn parse_rejects_excessive_duration() {
        let cfg = Config::parse([
            String::from("--case"),
            String::from("null"),
            String::from("--duration-ms"),
            String::from("99999"),
        ]);
        assert!(cfg.is_err());
    }

    #[test]
    fn parse_rejects_invalid_frames() {
        let zero = Config::parse([
            String::from("--case"),
            String::from("cave_baseline"),
            String::from("--frames"),
            String::from("0"),
        ]);
        let too_many = Config::parse([
            String::from("--case"),
            String::from("cave_baseline"),
            String::from("--frames"),
            String::from("9999"),
        ]);
        assert!(zero.is_err());
        assert!(too_many.is_err());
    }

    #[test]
    fn parse_rejects_missing_case() {
        let cfg = Config::parse(Vec::<String>::new());
        assert!(cfg.is_err());
    }

    #[test]
    fn parse_vm_rss_extracts_value() {
        let sample = "Name:\tapge-bench\nVmSize:\t12345 kB\nVmRSS:\t4096 kB\n";
        assert_eq!(parse_vm_rss_kb(sample), Some(4096));
        assert_eq!(parse_vm_rss_kb("Name:\tempty\n"), None);
    }

    #[test]
    fn null_case_produces_valid_metrics() {
        let res = run_case(&Config {
            case: BenchCase::Null,
            duration_ms: 5,
            frames: 1,
            save_preview: None,
            show_stats: false,
        });
        assert!(res.is_ok());
        if let Ok(m) = res {
            assert_eq!(m.case, BenchCase::Null);
            assert!(m.wall_ms.is_finite() && m.wall_ms >= 0.0);
            let json = m.to_json_line();
            assert!(json.starts_with("{\"case\":\"null\","));
            assert!(json.ends_with('}'));
        }
    }
}
