//! Talks to Bionic through its `lms` command-line tool.
use crate::core::log_stats::{self, Summary};
use crate::core::log_tail::LogTail;
use crate::core::model_list;
use crate::core::models::{DiskModel, LoadedModel};
use crate::core::pulse_policy::BionicHealth;
use crate::runner;
use std::path::PathBuf;
use std::time::Duration;

const QUICK_TIMEOUT: Duration = Duration::from_secs(20);
const LOAD_TIMEOUT: Duration = Duration::from_secs(600);

pub struct BionicClient {
    log_tail: LogTail,
}

/// `~/.lmstudio`, shared by Bionic and its `lms` tool on every OS.
pub fn lmstudio_home() -> PathBuf {
    dirs::home_dir().unwrap_or_default().join(".lmstudio")
}

pub fn lms_path() -> PathBuf {
    let name = if cfg!(windows) { "lms.exe" } else { "lms" };
    lmstudio_home().join("bin").join(name)
}

pub fn log_root() -> PathBuf {
    lmstudio_home()
        .join("apps")
        .join("bionic")
        .join("server-logs")
}

impl BionicClient {
    pub fn new() -> Self {
        Self {
            log_tail: LogTail::new(),
        }
    }

    pub async fn health(&self, app_running: bool) -> BionicHealth {
        if !app_running {
            return BionicHealth::AppNotRunning;
        }
        match self.loaded().await {
            Ok(_) => BionicHealth::Running,
            Err(_) => BionicHealth::ServerUnresponsive,
        }
    }

    pub async fn loaded(&self) -> Result<Vec<LoadedModel>, String> {
        let text = lms(&["ps", "--json"], QUICK_TIMEOUT).await?;
        model_list::decode_loaded(&text).map_err(|e| e.to_string())
    }

    pub async fn on_disk(&self) -> Result<Vec<DiskModel>, String> {
        let text = lms(&["ls", "--json"], QUICK_TIMEOUT).await?;
        model_list::decode_disk(&text).map_err(|e| e.to_string())
    }

    /// Loads with the model's own Bionic defaults (context length etc.).
    pub async fn load(&self, model_key: &str) -> Result<(), String> {
        lms(&["load", model_key, "-y"], LOAD_TIMEOUT)
            .await
            .map(|_| ())
    }

    pub async fn unload(&self, identifier: &str) -> Result<(), String> {
        lms(&["unload", identifier], QUICK_TIMEOUT)
            .await
            .map(|_| ())
    }

    /// Token stats for today, from Bionic's server logs (only new lines are read).
    pub fn todays_stats(&self) -> Summary {
        let today = chrono::Local::now().date_naive();
        self.log_tail
            .update(&log_stats::todays_log_files(&log_root(), today))
    }
}

async fn lms(args: &[&str], timeout: Duration) -> Result<String, String> {
    let path = lms_path();
    if !path.exists() {
        return Err(format!("Bionic's lms tool isn't at {}", path.display()));
    }
    let result = runner::run(&path, args, timeout).await?;
    if result.success {
        return Ok(result.output);
    }
    let message = result.output.trim();
    Err(if message.is_empty() {
        format!("lms {} failed", args[0])
    } else {
        message.to_string()
    })
}
