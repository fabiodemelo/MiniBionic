//! Decides what a pulse check should do. Pure, so it can be tested without Bionic.
use super::memory_policy;
use super::models::LoadedModel;
use serde::Serialize;
use std::collections::BTreeSet;
use std::time::{Duration, SystemTime};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum BionicHealth {
    Running,
    AppNotRunning,
    ServerUnresponsive,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PulseAction {
    RestartBionic,
    LoadModel(String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct PulseState {
    pub consecutive_failures: u32,
    pub last_restart: Option<SystemTime>,
}

pub struct PulsePolicy {
    /// Time to wait after a restart before restarting again (stops restart loops).
    pub restart_cooldown: Duration,
    /// Failed server checks in a row before a running Bionic is restarted.
    pub failures_before_restart: u32,
}

impl Default for PulsePolicy {
    fn default() -> Self {
        Self {
            restart_cooldown: Duration::from_secs(180),
            failures_before_restart: 2,
        }
    }
}

impl PulsePolicy {
    pub fn decide(
        &self,
        health: BionicHealth,
        loaded: &[LoadedModel],
        keep_loaded: &BTreeSet<String>,
        state: PulseState,
        now: SystemTime,
    ) -> (Vec<PulseAction>, PulseState) {
        match health {
            BionicHealth::Running => {
                // A ":N" copy counts as loaded, so a pinned model is never loaded twice.
                let missing = keep_loaded
                    .iter()
                    .filter(|key| !memory_policy::is_loaded(key, loaded))
                    .map(|key| PulseAction::LoadModel(key.clone()))
                    .collect();
                (
                    missing,
                    PulseState {
                        consecutive_failures: 0,
                        ..state
                    },
                )
            }
            BionicHealth::AppNotRunning => self.restart_if_allowed(
                PulseState {
                    consecutive_failures: 0,
                    ..state
                },
                now,
            ),
            BionicHealth::ServerUnresponsive => {
                let counted = PulseState {
                    consecutive_failures: state.consecutive_failures + 1,
                    ..state
                };
                if counted.consecutive_failures < self.failures_before_restart {
                    return (Vec::new(), counted);
                }
                self.restart_if_allowed(counted, now)
            }
        }
    }

    fn restart_if_allowed(
        &self,
        state: PulseState,
        now: SystemTime,
    ) -> (Vec<PulseAction>, PulseState) {
        let cooling = state
            .last_restart
            .and_then(|last| now.duration_since(last).ok())
            .is_some_and(|since| since < self.restart_cooldown);
        if cooling {
            return (Vec::new(), state);
        }
        (
            vec![PulseAction::RestartBionic],
            PulseState {
                consecutive_failures: 0,
                last_restart: Some(now),
            },
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::models::ModelActivity;

    fn now() -> SystemTime {
        SystemTime::UNIX_EPOCH + Duration::from_secs(1_000_000)
    }

    fn loaded(key: &str) -> LoadedModel {
        LoadedModel {
            model_key: key.into(),
            display_name: key.into(),
            identifier: key.into(),
            size_bytes: None,
            context_length: None,
            activity: ModelActivity::Idle,
            queued: 0,
            engine: None,
            quantization_name: None,
            last_used_time: None,
            activity_label: "Idle".into(),
            busy: false,
        }
    }

    fn keep(keys: &[&str]) -> BTreeSet<String> {
        keys.iter().map(|k| k.to_string()).collect()
    }

    #[test]
    fn starts_bionic_when_it_is_not_running() {
        let (actions, state) = PulsePolicy::default().decide(
            BionicHealth::AppNotRunning,
            &[],
            &keep(&[]),
            PulseState::default(),
            now(),
        );
        assert_eq!(actions, [PulseAction::RestartBionic]);
        assert_eq!(state.last_restart, Some(now()));
    }

    #[test]
    fn does_not_restart_again_inside_the_cooldown() {
        let state = PulseState {
            consecutive_failures: 0,
            last_restart: Some(now() - Duration::from_secs(60)),
        };
        let (actions, _) = PulsePolicy::default().decide(
            BionicHealth::AppNotRunning,
            &[],
            &keep(&[]),
            state,
            now(),
        );
        assert!(actions.is_empty());
    }

    #[test]
    fn restarts_again_once_the_cooldown_is_over() {
        let state = PulseState {
            consecutive_failures: 0,
            last_restart: Some(now() - Duration::from_secs(181)),
        };
        let (actions, _) = PulsePolicy::default().decide(
            BionicHealth::AppNotRunning,
            &[],
            &keep(&[]),
            state,
            now(),
        );
        assert_eq!(actions, [PulseAction::RestartBionic]);
    }

    #[test]
    fn one_failed_server_check_waits_the_second_restarts() {
        let policy = PulsePolicy::default();
        let (first, state) = policy.decide(
            BionicHealth::ServerUnresponsive,
            &[],
            &keep(&[]),
            PulseState::default(),
            now(),
        );
        assert!(first.is_empty());
        assert_eq!(state.consecutive_failures, 1);
        let (second, state) = policy.decide(
            BionicHealth::ServerUnresponsive,
            &[],
            &keep(&[]),
            state,
            now(),
        );
        assert_eq!(second, [PulseAction::RestartBionic]);
        assert_eq!(state.consecutive_failures, 0);
    }

    #[test]
    fn a_healthy_check_clears_the_failure_count() {
        let state = PulseState {
            consecutive_failures: 1,
            last_restart: None,
        };
        let (_, state) =
            PulsePolicy::default().decide(BionicHealth::Running, &[], &keep(&[]), state, now());
        assert_eq!(state.consecutive_failures, 0);
    }

    #[test]
    fn reloads_pinned_models_that_are_missing_in_a_stable_order() {
        let (actions, _) = PulsePolicy::default().decide(
            BionicHealth::Running,
            &[loaded("a")],
            &keep(&["c", "a", "b"]),
            PulseState::default(),
            now(),
        );
        assert_eq!(
            actions,
            [
                PulseAction::LoadModel("b".into()),
                PulseAction::LoadModel("c".into())
            ]
        );
    }

    #[test]
    fn does_not_load_models_while_bionic_is_down() {
        let (actions, _) = PulsePolicy::default().decide(
            BionicHealth::AppNotRunning,
            &[],
            &keep(&["a"]),
            PulseState::default(),
            now(),
        );
        assert!(!actions.contains(&PulseAction::LoadModel("a".into())));
    }

    #[test]
    fn a_pinned_model_loaded_as_a_copy_is_not_loaded_again() {
        let copy = LoadedModel {
            model_key: "other-key".into(),
            identifier: "qwen:2".into(),
            ..loaded("qwen")
        };
        let (actions, _) = PulsePolicy::default().decide(
            BionicHealth::Running,
            &[copy],
            &keep(&["qwen"]),
            PulseState::default(),
            now(),
        );
        assert!(actions.is_empty());
    }
}
