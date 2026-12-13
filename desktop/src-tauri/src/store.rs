//! Everything the panel shows, plus the pulse check that keeps Bionic up.
use crate::activity_log;
use crate::bionic_app;
use crate::client::BionicClient;
use crate::core::log_stats::Summary;
use crate::core::models::{DiskModel, LoadedModel};
use crate::core::pulse_policy::{BionicHealth, PulseAction, PulsePolicy, PulseState};
use crate::settings::Settings;
use crate::updater::UpdateStatus;
use chrono::{DateTime, Local};
use serde::Serialize;
use std::collections::BTreeSet;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, SystemTime};
use tauri::{AppHandle, Emitter, Manager};

pub const REFRESH_EVERY: Duration = Duration::from_secs(15);
/// The model list on disk rarely changes: re-read it every few refreshes.
const DISK_REFRESH_EVERY: u64 = 8;
const AFTER_RESTART_PAUSE: Duration = Duration::from_secs(5);
pub const STATE_EVENT: &str = "state";

#[derive(Default)]
struct Model {
    health: Option<BionicHealth>,
    loaded: Vec<LoadedModel>,
    on_disk: Vec<DiskModel>,
    stats: Summary,
    last_pulse: Option<DateTime<Local>>,
    last_restart: Option<DateTime<Local>>,
    restart_count: u32,
    refresh_count: u64,
    busy_keys: BTreeSet<String>,
    message: Option<String>,
    restarting: bool,
    pulse_state: PulseState,
}

pub struct Store {
    model: Mutex<Model>,
    settings: Mutex<Settings>,
    settings_path: PathBuf,
    client: BionicClient,
    policy: PulsePolicy,
    refresh_lock: tokio::sync::Mutex<()>,
    /// Bumped when the pulse settings change, so the old pulse loop stops.
    pulse_generation: AtomicU64,
}

/// What the panel and welcome window draw.
#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PanelState {
    health: BionicHealth,
    has_refreshed: bool,
    healthy: bool,
    busy: bool,
    loaded: Vec<LoadedModel>,
    on_disk: Vec<DiskModel>,
    stats: Summary,
    last_pulse: Option<String>,
    last_restart: Option<String>,
    restart_count: u32,
    busy_keys: Vec<String>,
    message: Option<String>,
    restarting: bool,
    pulse_enabled: bool,
    pulse_minutes: u32,
    keep_loaded: Vec<String>,
    version: String,
    update: UpdateStatus,
    platform: &'static str,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn clock(time: Option<DateTime<Local>>) -> Option<String> {
    time.map(|t| t.format("%H:%M").to_string())
}

impl Store {
    pub fn new(settings_path: PathBuf) -> Self {
        Self {
            model: Mutex::new(Model::default()),
            settings: Mutex::new(Settings::load(&settings_path)),
            settings_path,
            client: BionicClient::new(),
            policy: PulsePolicy::default(),
            refresh_lock: tokio::sync::Mutex::new(()),
            pulse_generation: AtomicU64::new(0),
        }
    }

    pub fn settings(&self) -> Settings {
        lock(&self.settings).clone()
    }

    /// Applies a change to the settings and saves them.
    pub fn update_settings(&self, change: impl FnOnce(Settings) -> Settings) {
        let updated = change(self.settings()).clamped();
        if let Err(error) = updated.save(&self.settings_path) {
            activity_log::write(&format!("couldn't save settings: {error}"));
        }
        *lock(&self.settings) = updated;
    }

    pub fn is_healthy(&self) -> bool {
        matches!(lock(&self.model).health, Some(BionicHealth::Running) | None)
    }

    pub fn is_busy(&self) -> bool {
        lock(&self.model).loaded.iter().any(|m| m.busy)
    }

    pub fn panel_state(&self, update: UpdateStatus) -> PanelState {
        let model = lock(&self.model);
        let settings = self.settings();
        let health = model.health.unwrap_or(BionicHealth::Running);
        PanelState {
            health,
            has_refreshed: model.health.is_some(),
            healthy: health == BionicHealth::Running,
            busy: model.loaded.iter().any(|m| m.busy),
            loaded: model.loaded.clone(),
            on_disk: model.on_disk.clone(),
            stats: model.stats.clone(),
            last_pulse: clock(model.last_pulse),
            last_restart: clock(model.last_restart),
            restart_count: model.restart_count,
            busy_keys: model.busy_keys.iter().cloned().collect(),
            message: model.message.clone(),
            restarting: model.restarting,
            pulse_enabled: settings.pulse_enabled,
            pulse_minutes: settings.pulse_minutes,
            keep_loaded: settings.keep_loaded.into_iter().collect(),
            version: env!("CARGO_PKG_VERSION").to_string(),
            update,
            platform: if cfg!(windows) { "windows" } else { "linux" },
        }
    }

    fn set_message(&self, message: impl Into<String>) {
        lock(&self.model).message = Some(message.into());
    }

    pub fn dismiss_message(&self) {
        lock(&self.model).message = None;
    }

    fn mark_busy(&self, key: &str, busy: bool) {
        let mut model = lock(&self.model);
        if busy {
            model.busy_keys.insert(key.to_string());
        } else {
            model.busy_keys.remove(key);
        }
    }

    // MARK: Refresh

    pub async fn refresh(&self, app: &AppHandle) {
        let _guard = self.refresh_lock.lock().await;
        let running = self.note_bionic_location();
        let health = self.client.health(running).await;
        let loaded = if health == BionicHealth::Running {
            self.client.loaded().await.unwrap_or_default()
        } else {
            Vec::new()
        };
        let (refresh_count, disk_empty) = {
            let model = lock(&self.model);
            (model.refresh_count, model.on_disk.is_empty())
        };
        let on_disk = if health == BionicHealth::Running
            && (disk_empty || refresh_count % DISK_REFRESH_EVERY == 0)
        {
            self.client.on_disk().await.ok()
        } else {
            None
        };
        let stats = self.client.todays_stats();
        {
            let mut model = lock(&self.model);
            model.health = Some(health);
            model.loaded = loaded;
            if let Some(on_disk) = on_disk {
                model.on_disk = on_disk;
            }
            if health == BionicHealth::Running {
                model.refresh_count += 1;
            }
            model.stats = stats;
        }
        emit_state(app);
    }

    /// True if Bionic is running; remembers where it runs from, for restarts.
    fn note_bionic_location(&self) -> bool {
        let snapshot = bionic_app::snapshot(&mut sysinfo::System::new());
        if let Some(path) = snapshot.launch_path {
            if self.settings().bionic_path.as_ref() != Some(&path) {
                self.update_settings(|s| Settings {
                    bionic_path: Some(path),
                    ..s
                });
            }
        }
        !snapshot.roots.is_empty()
    }

    // MARK: Pulse

    /// Starts a new pulse loop (stopping any earlier one) with the current settings.
    pub fn schedule_pulse(&self, app: &AppHandle) {
        let generation = self.pulse_generation.fetch_add(1, Ordering::SeqCst) + 1;
        let settings = self.settings();
        if !settings.pulse_enabled {
            return;
        }
        let every = Duration::from_secs(u64::from(settings.pulse_minutes.max(1)) * 60);
        let app = app.clone();
        tauri::async_runtime::spawn(async move {
            loop {
                tokio::time::sleep(every).await;
                let store = app.state::<Store>();
                if store.pulse_generation.load(Ordering::SeqCst) != generation {
                    return;
                }
                store.pulse(&app).await;
            }
        });
    }

    pub async fn pulse(&self, app: &AppHandle) {
        let running = self.note_bionic_location();
        let health = self.client.health(running).await;
        let current = if health == BionicHealth::Running {
            self.client.loaded().await.unwrap_or_default()
        } else {
            Vec::new()
        };
        let keep = self.settings().keep_loaded;
        let previous = lock(&self.model).pulse_state;
        let (actions, state) =
            self.policy
                .decide(health, &current, &keep, previous, SystemTime::now());
        {
            let mut model = lock(&self.model);
            model.pulse_state = state;
            model.last_pulse = Some(Local::now());
        }
        activity_log::write(&format!("pulse: {health:?} -> {actions:?}"));
        for action in actions {
            match action {
                PulseAction::RestartBionic => {
                    let reason = if health == BionicHealth::AppNotRunning {
                        "Bionic wasn't running"
                    } else {
                        "Bionic stopped answering"
                    };
                    self.restart_bionic(app, reason).await;
                }
                PulseAction::LoadModel(key) => self.load(app, &key).await,
            }
        }
        self.refresh(app).await;
    }

    // MARK: Actions

    pub async fn restart_bionic(&self, app: &AppHandle, reason: &str) {
        lock(&self.model).restarting = true;
        emit_state(app);
        let executable = bionic_app::find_executable(self.settings().bionic_path.as_deref());
        let result = match executable {
            None => Err("Bionic isn't installed where Mini Bionic can find it. Open it once and Mini Bionic will remember where it is.".to_string()),
            Some(path) if bionic_app::is_running() => bionic_app::restart(&path).await,
            Some(path) => bionic_app::launch(&path, false),
        };
        match result {
            Ok(()) => {
                let mut model = lock(&self.model);
                model.last_restart = Some(Local::now());
                model.restart_count += 1;
                model.message = Some(format!("Restarted Bionic: {reason}."));
                activity_log::write(&format!("restart: {reason}"));
            }
            Err(error) => {
                activity_log::write(&format!("restart failed: {error}"));
                self.set_message(format!("Restart failed: {error}"));
            }
        }
        tokio::time::sleep(AFTER_RESTART_PAUSE).await;
        lock(&self.model).restarting = false;
        self.refresh(app).await;
    }

    pub async fn load(&self, app: &AppHandle, key: &str) {
        self.mark_busy(key, true);
        emit_state(app);
        match self.client.load(key).await {
            Ok(()) => activity_log::write(&format!("loaded {key}")),
            Err(error) => {
                activity_log::write(&format!("load failed {key}: {error}"));
                self.set_message(format!("Couldn't load {key}: {error}"));
            }
        }
        self.mark_busy(key, false);
        self.refresh(app).await;
    }

    pub async fn eject(&self, app: &AppHandle, key: &str, identifier: &str) {
        self.mark_busy(key, true);
        emit_state(app);
        if let Err(error) = self.client.unload(identifier).await {
            self.set_message(format!("Couldn't eject {identifier}: {error}"));
        }
        self.mark_busy(key, false);
        self.refresh(app).await;
    }

    /// Unload then load again, with Bionic's saved defaults.
    pub async fn reload(&self, app: &AppHandle, key: &str, identifier: &str) {
        self.eject(app, key, identifier).await;
        self.load(app, key).await;
    }

    pub fn open_bionic(&self) {
        let found = bionic_app::find_executable(self.settings().bionic_path.as_deref());
        let result = found
            .ok_or_else(|| "Bionic isn't installed where Mini Bionic can find it.".to_string())
            .and_then(|path| bionic_app::launch(&path, true));
        if let Err(error) = result {
            self.set_message(error);
        }
    }

    pub fn toggle_keep(&self, key: &str) {
        self.update_settings(|s| {
            let mut keep = s.keep_loaded.clone();
            if !keep.remove(key) {
                keep.insert(key.to_string());
            }
            Settings {
                keep_loaded: keep,
                ..s
            }
        });
    }
}

/// Sends the current state to every open window.
pub fn emit_state(app: &AppHandle) {
    let store = app.state::<Store>();
    let update = app.state::<crate::updater::Updater>().status();
    let _ = app.emit(STATE_EVENT, store.panel_state(update));
}
