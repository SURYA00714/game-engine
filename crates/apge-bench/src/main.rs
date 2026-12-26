//! Phase 1 benchmark runner binary (`apge-bench`).
//!
//! Runs a single, isolated benchmark case specified via `--case` and emits
//! one strict JSON line to stdout for consumption by `benchmarks/run_benchmark.py`.

use std::env;
use std::fs;
use std::io::{self, Write};
use std::process::ExitCode;
use std::thread;
use std::time::{Duration, Instant};

const MAX_DURATION_MS: u64 = 5_000;

/// Supported benchmark cases for Phase 1.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum BenchCase {
    /// Trivial sleep-only baseline verifying end-to-end harness plumbing.
    Null,
    /// Deliberate non-zero exit used by harness tests to prove crash preservation.
    SelfCrash,
    /// Deliberate sleep exceeding harness timeout to prove timeout enforcement.
    SelfTimeout,
}

impl BenchCase {
    fn parse(raw: &str) -> Result<Self, String> {
        match raw {
            "null" => Ok(Self::Null),
            "self_crash" => Ok(Self::SelfCrash),
            "self_timeout" => Ok(Self::SelfTimeout),
            _ => Err(format!("unknown benchmark case: {raw}")),
        }
    }

    const fn as_str(self) -> &'static str {
        match self {
            Self::Null => "null",
            Self::SelfCrash => "self_crash",
            Self::SelfTimeout => "self_timeout",
        }
    }
}

/// Validated CLI arguments.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Config {
    case: BenchCase,
    duration_ms: u64,
}

impl Config {
    fn parse<I>(args: I) -> Result<Self, String>
    where
        I: IntoIterator<Item = String>,
    {
        let mut iter = args.into_iter();
        let mut case: Option<BenchCase> = None;
        let mut duration_ms: u64 = 10;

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
                "--list-cases" => {
                    return Err(String::from("__LIST_CASES__"));
                }
                other => return Err(format!("unexpected argument: {other}")),
            }
        }

        let case = case.ok_or_else(|| String::from("missing required flag: --case"))?;
        Ok(Self { case, duration_ms })
    }
}

/// Measured output of a single benchmark run.
#[derive(Debug, Clone, Copy, PartialEq)]
struct BenchMetrics {
    case: BenchCase,
    wall_ms: f64,
    rss_kb: u64,
    frames: u64,
}

impl BenchMetrics {
    fn to_json_line(self) -> String {
        format!(
            "{{\"case\":\"{}\",\"wall_ms\":{:.3},\"rss_kb\":{},\"frames\":{}}}",
            self.case.as_str(),
            self.wall_ms,
            self.rss_kb,
            self.frames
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

fn run_case(cfg: Config) -> Result<BenchMetrics, String> {
    match cfg.case {
        BenchCase::Null => {
            let start = Instant::now();
            thread::sleep(Duration::from_millis(cfg.duration_ms));
            let wall_ms = start.elapsed().as_secs_f64() * 1_000.0;
            Ok(BenchMetrics {
                case: BenchCase::Null,
                wall_ms,
                rss_kb: read_rss_kb(),
                frames: 0,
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
            write_line(&mut out, "null");
            write_line(&mut out, "self_crash");
            write_line(&mut out, "self_timeout");
            return ExitCode::SUCCESS;
        }
        Err(err) => {
            let mut stderr = io::stderr().lock();
            write_line(&mut stderr, &format!("error: {err}"));
            return ExitCode::from(2);
        }
    };

    match run_case(cfg) {
        Ok(metrics) => {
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
                duration_ms: 25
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
        let res = run_case(Config {
            case: BenchCase::Null,
            duration_ms: 5,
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
