use serde::Serialize;

/// What a loaded model is doing right now, from `lms ps --json` "status".
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ModelActivity {
    Idle,
    Generating,
    ProcessingPrompt,
    Loading,
    Other(String),
}

impl ModelActivity {
    pub fn from_raw(raw: Option<&str>) -> Self {
        match raw.map(str::to_lowercase).as_deref() {
            None | Some("idle") => Self::Idle,
            Some("generating") => Self::Generating,
            Some("processingprompt") | Some("processing_prompt") => Self::ProcessingPrompt,
            Some("loading") => Self::Loading,
            Some(other) => Self::Other(other.to_string()),
        }
    }

    pub fn is_busy(&self) -> bool {
        matches!(
            self,
            Self::Generating | Self::ProcessingPrompt | Self::Loading
        )
    }

    pub fn label(&self) -> String {
        match self {
            Self::Idle => "Idle".into(),
            Self::Generating => "Generating".into(),
            Self::ProcessingPrompt => "Reading prompt".into(),
            Self::Loading => "Loading".into(),
            Self::Other(value) => capitalize(value),
        }
    }
}

fn capitalize(value: &str) -> String {
    let mut chars = value.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().chain(chars).collect(),
        None => String::new(),
    }
}

/// A model loaded in Bionic (one row of `lms ps --json`).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LoadedModel {
    pub model_key: String,
    pub display_name: String,
    pub identifier: String,
    pub size_bytes: Option<i64>,
    pub context_length: Option<i64>,
    #[serde(skip)]
    pub activity: ModelActivity,
    pub queued: i64,
    pub engine: Option<String>,
    pub quantization_name: Option<String>,
    /// When Bionic last used it, in milliseconds since 1970.
    pub last_used_time: Option<i64>,
    /// Filled from `activity` for the panel.
    pub activity_label: String,
    pub busy: bool,
}

/// A model on disk (one row of `lms ls --json`).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DiskModel {
    pub model_key: String,
    pub display_name: String,
    pub size_bytes: Option<i64>,
    pub params_string: Option<String>,
    pub quantization_name: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn activity_reads_known_statuses_case_insensitively() {
        assert_eq!(ModelActivity::from_raw(None), ModelActivity::Idle);
        assert_eq!(ModelActivity::from_raw(Some("IDLE")), ModelActivity::Idle);
        assert_eq!(
            ModelActivity::from_raw(Some("generating")),
            ModelActivity::Generating
        );
        assert_eq!(
            ModelActivity::from_raw(Some("processingPrompt")),
            ModelActivity::ProcessingPrompt
        );
        assert_eq!(
            ModelActivity::from_raw(Some("processing_prompt")),
            ModelActivity::ProcessingPrompt
        );
        assert_eq!(
            ModelActivity::from_raw(Some("Loading")),
            ModelActivity::Loading
        );
    }

    #[test]
    fn unknown_status_is_kept_and_capitalized() {
        let activity = ModelActivity::from_raw(Some("warming"));
        assert_eq!(activity, ModelActivity::Other("warming".into()));
        assert_eq!(activity.label(), "Warming");
        assert!(!activity.is_busy());
    }

    #[test]
    fn busy_states_are_generating_reading_and_loading() {
        assert!(ModelActivity::Generating.is_busy());
        assert!(ModelActivity::ProcessingPrompt.is_busy());
        assert!(ModelActivity::Loading.is_busy());
        assert!(!ModelActivity::Idle.is_busy());
    }
}
