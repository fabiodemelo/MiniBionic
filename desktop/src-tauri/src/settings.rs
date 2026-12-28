//! What Mini Bionic remembers between launches, saved as JSON in the app's config folder.
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

pub const MINUTES_MIN: u32 = 1;
pub const MINUTES_MAX: u32 = 120;
pub const LIMIT_MIN_GB: u32 = 2;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    pub pulse_enabled: bool,
    pub pulse_minutes: u32,
    pub keep_loaded: BTreeSet<String>,
    /// Keep Bionic under this many GB. None: 75% of the computer's memory.
    pub memory_limit_gb: Option<u32>,
    /// The version whose welcome window was last shown.
    pub last_seen_version: Option<String>,
    /// Where Bionic was last seen running, so it can be started again from there.
    pub bionic_path: Option<PathBuf>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            pulse_enabled: true,
            pulse_minutes: 5,
            keep_loaded: BTreeSet::new(),
            memory_limit_gb: None,
            last_seen_version: None,
            bionic_path: None,
        }
    }
}

impl Settings {
    /// A missing or unreadable file gives the defaults.
    pub fn load(path: &Path) -> Self {
        std::fs::read_to_string(path)
            .ok()
            .and_then(|text| serde_json::from_str::<Settings>(&text).ok())
            .map(Settings::clamped)
            .unwrap_or_default()
    }

    pub fn save(&self, path: &Path) -> Result<(), String> {
        if let Some(folder) = path.parent() {
            std::fs::create_dir_all(folder).map_err(|e| e.to_string())?;
        }
        let text = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        let temp = path.with_extension("json.tmp");
        std::fs::write(&temp, text).map_err(|e| e.to_string())?;
        std::fs::rename(&temp, path).map_err(|e| e.to_string())
    }

    pub fn clamped(self) -> Self {
        Self {
            pulse_minutes: self.pulse_minutes.clamp(MINUTES_MIN, MINUTES_MAX),
            memory_limit_gb: self.memory_limit_gb.map(|gb| gb.max(LIMIT_MIN_GB)),
            ..self
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_file_gives_defaults() {
        let settings = Settings::load(Path::new("/no/such/settings.json"));
        assert_eq!(settings, Settings::default());
        assert!(settings.pulse_enabled);
        assert_eq!(settings.pulse_minutes, 5);
    }

    #[test]
    fn saves_and_loads_the_same_settings() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("nested").join("settings.json");
        let settings = Settings {
            pulse_minutes: 9,
            keep_loaded: ["a".to_string()].into(),
            last_seen_version: Some("1.2.0".into()),
            ..Settings::default()
        };
        settings.save(&path).unwrap();
        assert_eq!(Settings::load(&path), settings);
    }

    #[test]
    fn unknown_or_missing_fields_keep_defaults_and_minutes_are_clamped() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("settings.json");
        std::fs::write(&path, r#"{"pulseMinutes": 999, "somethingNew": true}"#).unwrap();
        let settings = Settings::load(&path);
        assert_eq!(settings.pulse_minutes, MINUTES_MAX);
        assert!(settings.pulse_enabled);
    }

    #[test]
    fn a_corrupt_file_gives_defaults() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("settings.json");
        std::fs::write(&path, "{not json").unwrap();
        assert_eq!(Settings::load(&path), Settings::default());
    }

    #[test]
    fn memory_limit_defaults_to_none_and_is_never_below_the_minimum() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("settings.json");
        assert_eq!(Settings::load(&path).memory_limit_gb, None);
        std::fs::write(&path, r#"{"memoryLimitGb": 0}"#).unwrap();
        assert_eq!(Settings::load(&path).memory_limit_gb, Some(LIMIT_MIN_GB));
    }
}
