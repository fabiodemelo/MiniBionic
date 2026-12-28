//! Talks to Bionic through its `lms` command-line tool.
use crate::core::log_stats::{self, Summary};
use crate::core::log_tail::LogTail;
use crate::core::model_list;
use crate::core::models::{DiskModel, LoadedModel};
use crate::core::pulse_policy::BionicHealth;
use crate::runner;
use std::path::{Path, PathBuf};
use std::time::Duration;

const QUICK_TIMEOUT: Duration = Duration::from_secs(20);
const LOAD_TIMEOUT: Duration = Duration::from_secs(600);

/// With this set, `lms` only connects to the server the file names. Without it, `lms`
/// starts Bionic when it's closed, so a status check would undo the user quitting it.
const SERVER_INFO_VARIABLE: &str = "LMS_API_SERVER_INFO_PATH";
const CANNOT_CONNECT: &str = "Failed to connect using";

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

/// Where Bionic writes its server's port while it runs. Older versions used the folder
/// shared with LM Studio.
fn server_info_path(home: &Path, exists: impl Fn(&Path) -> bool) -> PathBuf {
    let file = Path::new(".internal").join("http-server.json");
    let own = home.join("apps").join("bionic").join(&file);
    let shared = home.join(&file);
    if !exists(&own) && exists(&shared) {
        shared
    } else {
        own
    }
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
    let server_info = server_info_path(&lmstudio_home(), Path::exists);
    let env = [(SERVER_INFO_VARIABLE, server_info.as_os_str())];
    let result = runner::run(&path, args, &env, timeout).await?;
    if result.success {
        return Ok(result.output);
    }
    Err(failure_message(args[0], result.output.trim()))
}

fn failure_message(command: &str, output: &str) -> String {
    if output.contains(CANNOT_CONNECT) {
        "Bionic isn't running.".to_string()
    } else if output.is_empty() {
        format!("lms {command} failed")
    } else {
        output.to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uses_bionics_own_server_file_and_the_shared_one_only_when_missing() {
        let home = Path::new("home");
        let own = home.join("apps/bionic/.internal/http-server.json");
        let shared = home.join(".internal/http-server.json");
        assert_eq!(server_info_path(home, |_| true), own);
        assert_eq!(server_info_path(home, |p| p == shared), shared);
        assert_eq!(server_info_path(home, |_| false), own);
    }

    #[test]
    fn a_closed_bionic_gives_a_plain_message() {
        let output = "Error: Failed to connect using /x/http-server.json.";
        assert_eq!(failure_message("load", output), "Bionic isn't running.");
        assert_eq!(failure_message("load", ""), "lms load failed");
        assert_eq!(failure_message("load", "no memory"), "no memory");
    }
}
