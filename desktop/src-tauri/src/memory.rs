//! Live memory figures: Bionic and everything it started (its model engines included),
//! the whole computer, and Mini Bionic itself.
use crate::bionic_app;
use serde::Serialize;
use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, System};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MemorySnapshot {
    pub bionic_bytes: u64,
    pub used_bytes: u64,
    pub total_bytes: u64,
    pub own_bytes: u64,
    pub used_fraction: f64,
}

pub fn snapshot(system: &mut System) -> MemorySnapshot {
    let bionic = bionic_app::snapshot(system);
    system.refresh_memory();
    let own_pid = Pid::from_u32(std::process::id());
    system.refresh_processes_specifics(
        ProcessesToUpdate::Some(&[own_pid]),
        false,
        ProcessRefreshKind::nothing().with_memory(),
    );
    let own_bytes = system.process(own_pid).map(|p| p.memory()).unwrap_or(0);
    let (used, total) = (system.used_memory(), system.total_memory());
    MemorySnapshot {
        bionic_bytes: bionic.tree_bytes,
        used_bytes: used,
        total_bytes: total,
        own_bytes,
        used_fraction: if total == 0 {
            0.0
        } else {
            used as f64 / total as f64
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_this_machines_memory() {
        let memory = snapshot(&mut System::new());
        assert!(memory.total_bytes > 0);
        assert!(memory.own_bytes > 0);
        assert!((0.0..=1.0).contains(&memory.used_fraction));
    }
}
