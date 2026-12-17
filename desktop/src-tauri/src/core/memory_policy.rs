//! Keeps Bionic under a memory limit and stops a model from being loaded twice.
//! Pure, so it can be tested without Bionic. Same rules as the Mac's MemoryPolicy.
use super::models::LoadedModel;
use std::collections::{BTreeMap, BTreeSet};

const BYTES_PER_GB: f64 = 1_073_741_824.0;
const DEFAULT_SHARE: f64 = 0.75;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LoadDecision {
    Allowed,
    /// A copy is already loaded (or loading): loading again would make a duplicate.
    AlreadyLoaded,
    /// Bionic's memory plus the model would go over the limit.
    OverLimit {
        projected_bytes: i64,
    },
}

/// The default limit: 75% of the computer's memory, in whole GB.
pub fn default_limit_gb(total_bytes: u64) -> u32 {
    ((total_bytes as f64 * DEFAULT_SHARE / BYTES_PER_GB) as u32).max(1)
}

/// "model:2" -> "model". Bionic names extra copies of a model with a ":N" suffix.
pub fn base_identifier(identifier: &str) -> &str {
    match identifier.rsplit_once(':') {
        Some((base, suffix))
            if !suffix.is_empty() && suffix.chars().all(|c| c.is_ascii_digit()) =>
        {
            base
        }
        _ => identifier,
    }
}

pub fn is_loaded(model_key: &str, loaded: &[LoadedModel]) -> bool {
    loaded
        .iter()
        .any(|m| m.model_key == model_key || base_identifier(&m.identifier) == model_key)
}

pub fn load_decision(
    model_key: &str,
    size_bytes: Option<i64>,
    loaded: &[LoadedModel],
    loading: &BTreeSet<String>,
    bionic_bytes: i64,
    limit_bytes: i64,
) -> LoadDecision {
    if loading.contains(model_key) || is_loaded(model_key, loaded) {
        return LoadDecision::AlreadyLoaded;
    }
    let projected_bytes = bionic_bytes + size_bytes.unwrap_or(0);
    if projected_bytes > limit_bytes {
        LoadDecision::OverLimit { projected_bytes }
    } else {
        LoadDecision::Allowed
    }
}

fn copy_number(model: &LoadedModel) -> u64 {
    let base = base_identifier(&model.identifier);
    if base == model.identifier {
        return 0;
    }
    model.identifier[base.len() + 1..].parse().unwrap_or(0)
}

/// Extra copies of a model: every instance but the first (the plain name, else the lowest ":N").
pub fn duplicates(loaded: &[LoadedModel]) -> Vec<LoadedModel> {
    let mut groups: BTreeMap<&str, Vec<&LoadedModel>> = BTreeMap::new();
    for model in loaded {
        groups
            .entry(base_identifier(&model.identifier))
            .or_default()
            .push(model);
    }
    let mut extras: Vec<LoadedModel> = groups
        .into_values()
        .flat_map(|mut group| {
            group.sort_by_key(|m| copy_number(m));
            group.into_iter().skip(1).cloned().collect::<Vec<_>>()
        })
        .collect();
    extras.sort_by(|a, b| a.identifier.cmp(&b.identifier));
    extras
}

/// What to unload to get Bionic back under the limit: extra copies first, then idle
/// models, least recently used first. Never a pinned model, never one that's working.
pub fn unload_plan(
    loaded: &[LoadedModel],
    bionic_bytes: i64,
    limit_bytes: i64,
    pinned: &BTreeSet<String>,
) -> Vec<LoadedModel> {
    let mut excess = bionic_bytes - limit_bytes;
    if excess <= 0 {
        return Vec::new();
    }
    let extras: Vec<LoadedModel> = duplicates(loaded)
        .into_iter()
        .filter(|m| !m.activity.is_busy())
        .collect();
    let extra_ids: BTreeSet<&str> = extras.iter().map(|m| m.identifier.as_str()).collect();
    let mut idle: Vec<&LoadedModel> = loaded
        .iter()
        .filter(|m| {
            !extra_ids.contains(m.identifier.as_str())
                && !m.activity.is_busy()
                && !pinned.contains(&m.model_key)
        })
        .collect();
    idle.sort_by(|a, b| {
        (a.last_used_time.unwrap_or(0), &a.identifier)
            .cmp(&(b.last_used_time.unwrap_or(0), &b.identifier))
    });
    let mut plan = Vec::new();
    for model in extras.iter().chain(idle) {
        if excess <= 0 {
            break;
        }
        plan.push(model.clone());
        excess -= model.size_bytes.unwrap_or(0);
    }
    plan
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::models::ModelActivity;

    const GB: i64 = 1_000_000_000;

    fn model(identifier: &str, size_gb: i64, busy: bool, used: Option<i64>) -> LoadedModel {
        let activity = if busy {
            ModelActivity::Generating
        } else {
            ModelActivity::Idle
        };
        LoadedModel {
            model_key: base_identifier(identifier).into(),
            display_name: identifier.into(),
            identifier: identifier.into(),
            size_bytes: Some(size_gb * GB),
            context_length: None,
            activity_label: activity.label(),
            busy: activity.is_busy(),
            activity,
            queued: 0,
            engine: None,
            quantization_name: None,
            last_used_time: used,
        }
    }

    fn idle(identifier: &str, size_gb: i64) -> LoadedModel {
        model(identifier, size_gb, false, None)
    }

    fn set(keys: &[&str]) -> BTreeSet<String> {
        keys.iter().map(|k| k.to_string()).collect()
    }

    fn ids(models: &[LoadedModel]) -> Vec<&str> {
        models.iter().map(|m| m.identifier.as_str()).collect()
    }

    #[test]
    fn reads_the_model_behind_a_copy() {
        assert_eq!(base_identifier("qwen:3"), "qwen");
        assert_eq!(base_identifier("qwen"), "qwen");
        assert_eq!(base_identifier("org/model:q4"), "org/model:q4");
    }

    #[test]
    fn never_loads_a_model_that_has_a_copy_loaded() {
        let loaded = [idle("qwen:2", 35)];
        let decision = load_decision("qwen", Some(35 * GB), &loaded, &set(&[]), 0, 100 * GB);
        assert_eq!(decision, LoadDecision::AlreadyLoaded);
    }

    #[test]
    fn never_starts_a_second_load_while_one_runs() {
        let decision = load_decision("qwen", Some(1), &[], &set(&["qwen"]), 0, 100 * GB);
        assert_eq!(decision, LoadDecision::AlreadyLoaded);
    }

    #[test]
    fn refuses_a_load_over_the_limit() {
        let over = load_decision("qwen", Some(35 * GB), &[], &set(&[]), 70 * GB, 96 * GB);
        assert_eq!(
            over,
            LoadDecision::OverLimit {
                projected_bytes: 105 * GB
            }
        );
        let fits = load_decision("qwen", Some(20 * GB), &[], &set(&[]), 70 * GB, 96 * GB);
        assert_eq!(fits, LoadDecision::Allowed);
    }

    #[test]
    fn default_limit_is_three_quarters_of_memory() {
        assert_eq!(default_limit_gb(128 * 1_073_741_824), 96);
        assert_eq!(default_limit_gb(16 * 1_073_741_824), 12);
    }

    #[test]
    fn finds_extra_copies_and_keeps_the_first() {
        let loaded = [
            idle("qwen:3", 10),
            idle("qwen", 10),
            idle("qwen:2", 10),
            idle("inkling", 10),
        ];
        assert_eq!(ids(&duplicates(&loaded)), ["qwen:2", "qwen:3"]);
    }

    #[test]
    fn under_the_limit_nothing_is_unloaded() {
        assert!(unload_plan(&[idle("a", 10)], 50 * GB, 96 * GB, &set(&[])).is_empty());
    }

    #[test]
    fn unloads_copies_first_then_oldest_idle() {
        let loaded = [
            idle("qwen", 35),
            idle("qwen:2", 35),
            model("old", 10, false, Some(100)),
            model("new", 10, false, Some(900)),
        ];
        let plan = unload_plan(&loaded, 140 * GB, 96 * GB, &set(&["qwen"]));
        assert_eq!(ids(&plan), ["qwen:2", "old"]);
    }

    #[test]
    fn never_unloads_pinned_or_working_models() {
        let loaded = [
            model("pinned", 50, false, Some(1)),
            model("busy", 50, true, None),
            model("idle", 10, false, Some(5)),
        ];
        let plan = unload_plan(&loaded, 200 * GB, 50 * GB, &set(&["pinned"]));
        assert_eq!(ids(&plan), ["idle"]);
    }

    #[test]
    fn a_working_copy_is_left_alone() {
        let loaded = [idle("qwen", 35), model("qwen:2", 35, true, None)];
        assert!(unload_plan(&loaded, 100 * GB, 50 * GB, &set(&["qwen"])).is_empty());
    }
}
