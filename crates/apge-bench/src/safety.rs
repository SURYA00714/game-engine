//! Hard resource budgets and predictable failure-recovery paths (Phase 5).
//!
//! Pure safe Rust (`unsafe_code = deny`). Prevents unbounded queue growth,
//! excessive per-tick rebuild spikes, and memory exhaustion on constrained hardware.

/// Configurable hard ceilings for engine workloads on low-end hardware.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BudgetPolicy {
    /// Maximum allowed process RSS in KiB before halting new work.
    pub max_rss_kb: u64,
    /// Maximum number of queued dirty chunks accepted before shedding new edits.
    pub max_queue_depth: usize,
    /// Maximum chunks rebuilt in a single tick (smooths frame-time spikes).
    pub max_rebuilds_per_tick: usize,
    /// Maximum resident chunks permitted in a `ChunkWorld`.
    pub max_active_chunks: usize,
}

impl Default for BudgetPolicy {
    fn default() -> Self {
        Self {
            // 512 MiB ceiling leaves plenty of headroom on a 7 GiB shared-RAM machine.
            max_rss_kb: 512 * 1024,
            max_queue_depth: 128,
            max_rebuilds_per_tick: 8,
            max_active_chunks: 4_096,
        }
    }
}

impl BudgetPolicy {
    /// Validates that no policy ceiling is zero.
    pub fn validate(self) -> Result<Self, String> {
        if self.max_rss_kb == 0 {
            return Err(String::from("max_rss_kb must be > 0"));
        }
        if self.max_queue_depth == 0 {
            return Err(String::from("max_queue_depth must be > 0"));
        }
        if self.max_rebuilds_per_tick == 0 {
            return Err(String::from("max_rebuilds_per_tick must be > 0"));
        }
        if self.max_active_chunks == 0 {
            return Err(String::from("max_active_chunks must be > 0"));
        }
        Ok(self)
    }
}

/// Recovery action chosen when a budget ceiling is tripped.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryAction {
    /// Reject the incoming edit while keeping last known-good state intact.
    ShedEdit,
    /// Pause new work submission and preserve completed measurements.
    HaltWork,
}

/// Structured failure report emitted when a safety limit is breached.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecoveryReport {
    /// Pipeline stage where the check failed.
    pub stage: &'static str,
    /// Human-readable reason.
    pub reason: String,
    /// Observed value that breached the limit.
    pub observed: u64,
    /// Configured ceiling value.
    pub limit: u64,
    /// Safe recovery action taken.
    pub action: RecoveryAction,
}

/// Runtime guard enforcing a validated `BudgetPolicy`.
#[derive(Debug, Clone, Copy)]
pub struct SafetyGuard {
    policy: BudgetPolicy,
    shed_count: u64,
    halt_count: u64,
}

impl SafetyGuard {
    /// Constructs a guard from a validated policy.
    pub fn new(policy: BudgetPolicy) -> Result<Self, String> {
        Ok(Self {
            policy: policy.validate()?,
            shed_count: 0,
            halt_count: 0,
        })
    }

    /// Checks whether current process RSS stays within `max_rss_kb`.
    pub fn check_rss(&mut self, current_rss_kb: u64) -> Result<(), RecoveryReport> {
        if current_rss_kb > self.policy.max_rss_kb {
            self.halt_count += 1;
            return Err(RecoveryReport {
                stage: "memory_budget",
                reason: String::from("process RSS exceeded configured ceiling"),
                observed: current_rss_kb,
                limit: self.policy.max_rss_kb,
                action: RecoveryAction::HaltWork,
            });
        }
        Ok(())
    }

    /// Checks whether a new edit may enter the dirty queue without violating budgets.
    pub fn admit_edit(
        &mut self,
        pending_queue_len: usize,
        active_chunks: usize,
        current_rss_kb: u64,
    ) -> Result<(), RecoveryReport> {
        self.check_rss(current_rss_kb)?;
        if active_chunks > self.policy.max_active_chunks {
            self.halt_count += 1;
            return Err(RecoveryReport {
                stage: "chunk_budget",
                reason: String::from("active chunk count exceeded ceiling"),
                observed: active_chunks as u64,
                limit: self.policy.max_active_chunks as u64,
                action: RecoveryAction::HaltWork,
            });
        }
        if pending_queue_len >= self.policy.max_queue_depth {
            self.shed_count += 1;
            return Err(RecoveryReport {
                stage: "edit_queue_budget",
                reason: String::from("dirty queue full; shedding incoming edit"),
                observed: pending_queue_len as u64,
                limit: self.policy.max_queue_depth as u64,
                action: RecoveryAction::ShedEdit,
            });
        }
        Ok(())
    }

    /// Clamps rebuild work for a single tick to `max_rebuilds_per_tick`.
    pub fn clamp_rebuilds(&self, pending_queue_len: usize) -> usize {
        pending_queue_len.min(self.policy.max_rebuilds_per_tick)
    }

    /// Total edits shed due to queue saturation.
    pub const fn shed_count(&self) -> u64 {
        self.shed_count
    }

    /// Total hard halts triggered due to memory/chunk ceilings.
    pub const fn halt_count(&self) -> u64 {
        self.halt_count
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn policy_rejects_zero_ceilings() {
        let bad = BudgetPolicy {
            max_rss_kb: 0,
            ..BudgetPolicy::default()
        };
        assert!(SafetyGuard::new(bad).is_err());
    }

    #[test]
    fn queue_flood_sheds_excess_and_preserves_counts() -> Result<(), String> {
        let policy = BudgetPolicy {
            max_rss_kb: 512 * 1024,
            max_queue_depth: 4,
            max_rebuilds_per_tick: 2,
            max_active_chunks: 64,
        };
        let mut guard = SafetyGuard::new(policy)?;
        let mut queued = 0_usize;
        for _ in 0..10 {
            if guard.admit_edit(queued, 64, 16_384).is_ok() {
                queued += 1;
            }
        }
        assert_eq!(queued, 4);
        assert_eq!(guard.shed_count(), 6);
        assert_eq!(guard.halt_count(), 0);
        assert_eq!(guard.clamp_rebuilds(queued), 2);
        Ok(())
    }

    #[test]
    fn rss_and_chunk_ceilings_halt_cleanly() -> Result<(), String> {
        let policy = BudgetPolicy {
            max_rss_kb: 64 * 1024,
            max_queue_depth: 16,
            max_rebuilds_per_tick: 4,
            max_active_chunks: 32,
        };
        let mut guard = SafetyGuard::new(policy)?;
        let rss_err = guard.admit_edit(0, 16, 128 * 1024);
        assert!(matches!(
            rss_err,
            Err(RecoveryReport {
                stage: "memory_budget",
                action: RecoveryAction::HaltWork,
                ..
            })
        ));
        let chunk_err = guard.admit_edit(0, 64, 16 * 1024);
        assert!(matches!(
            chunk_err,
            Err(RecoveryReport {
                stage: "chunk_budget",
                action: RecoveryAction::HaltWork,
                ..
            })
        ));
        assert_eq!(guard.halt_count(), 2);
        Ok(())
    }
}
