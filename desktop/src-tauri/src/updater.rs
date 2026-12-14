//! Checks this repository's latest GitHub release for a newer Mini Bionic and installs it:
//! download, check its signature against the key built into the app, install, reopen.
use crate::activity_log;
use crate::store::emit_state;
use serde::Serialize;
use std::sync::Mutex;
use std::time::Duration;
use tauri::AppHandle;
use tauri_plugin_updater::{Update, UpdaterExt};

pub const CHECK_EVERY: Duration = Duration::from_secs(6 * 60 * 60);
const REOPEN_PAUSE: Duration = Duration::from_millis(900);

/// The steps of an install, in order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Stage {
    Downloading,
    Verifying,
    Installing,
    Reopening,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "phase", rename_all = "camelCase")]
pub enum UpdateStatus {
    Idle,
    Available { version: String },
    Working { stage: Stage, version: String },
    Failed { reason: String },
}

pub struct Updater {
    status: Mutex<UpdateStatus>,
    pending: Mutex<Option<Update>>,
}

impl Updater {
    pub fn new() -> Self {
        Self {
            status: Mutex::new(UpdateStatus::Idle),
            pending: Mutex::new(None),
        }
    }

    pub fn status(&self) -> UpdateStatus {
        self.status
            .lock()
            .map(|s| s.clone())
            .unwrap_or(UpdateStatus::Idle)
    }

    fn set(&self, app: &AppHandle, status: UpdateStatus) {
        if let Ok(mut current) = self.status.lock() {
            *current = status;
        }
        emit_state(app);
    }

    pub async fn check(&self, app: &AppHandle) {
        if matches!(
            self.status(),
            UpdateStatus::Working { .. } | UpdateStatus::Available { .. }
        ) {
            return;
        }
        let found = match app.updater() {
            Ok(updater) => updater.check().await,
            Err(error) => Err(error),
        };
        match found {
            Ok(Some(update)) => {
                let version = update.version.clone();
                if let Ok(mut pending) = self.pending.lock() {
                    *pending = Some(update);
                }
                self.set(app, UpdateStatus::Available { version });
            }
            Ok(None) => {}
            Err(error) => activity_log::write(&format!("update check failed: {error}")),
        }
    }

    pub async fn install_now(&self, app: &AppHandle) {
        let Some(update) = self.pending.lock().ok().and_then(|p| p.clone()) else {
            return;
        };
        let version = update.version.clone();
        let working = |stage| UpdateStatus::Working {
            stage,
            version: version.clone(),
        };
        crate::windows::show_welcome(app, crate::windows::WelcomeMode::Updating);
        self.set(app, working(Stage::Downloading));
        let result = async {
            let bytes = update
                .download(|_, _| {}, || self.set(app, working(Stage::Verifying)))
                .await
                .map_err(|e| e.to_string())?;
            self.set(app, working(Stage::Installing));
            update.install(bytes).map_err(|e| e.to_string())
        }
        .await;
        match result {
            Ok(()) => {
                activity_log::write(&format!("updated to {version}"));
                self.set(app, working(Stage::Reopening));
                tokio::time::sleep(REOPEN_PAUSE).await;
                app.restart();
            }
            Err(error) => {
                activity_log::write(&format!("update failed: {error}"));
                self.set(
                    app,
                    UpdateStatus::Failed {
                        reason: format!("Update failed: {error}"),
                    },
                );
            }
        }
    }

    pub fn dismiss_failure(&self, app: &AppHandle) {
        let pending = self
            .pending
            .lock()
            .ok()
            .and_then(|p| p.as_ref().map(|u| u.version.clone()));
        let status = match pending {
            Some(version) => UpdateStatus::Available { version },
            None => UpdateStatus::Idle,
        };
        self.set(app, status);
    }
}

/// Checks now, then every few hours.
pub fn start(app: &AppHandle) {
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        loop {
            {
                use tauri::Manager;
                app.state::<Updater>().check(&app).await;
            }
            tokio::time::sleep(CHECK_EVERY).await;
        }
    });
}
