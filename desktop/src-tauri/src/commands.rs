//! What the panel and welcome window can ask for.
use crate::memory::{self, MemorySnapshot};
use crate::settings::Settings;
use crate::store::{emit_state, PanelState, Store};
use crate::updater::Updater;
use crate::windows;
use serde::Serialize;
use std::sync::Mutex;
use tauri::{AppHandle, Manager, State};
use tauri_plugin_autostart::ManagerExt;
use tauri_plugin_opener::OpenerExt;

/// Links the panel may open: our site and this repository on GitHub.
const ALLOWED_LINKS: [&str; 2] = [
    "https://www.demelos.com",
    "https://github.com/fabiodemelo/MiniBionic",
];

fn spawn<F>(app: &AppHandle, work: impl FnOnce(AppHandle) -> F + Send + 'static)
where
    F: std::future::Future<Output = ()> + Send + 'static,
{
    let app = app.clone();
    tauri::async_runtime::spawn(async move { work(app).await });
}

#[tauri::command]
pub fn get_state(store: State<'_, Store>, updater: State<'_, Updater>) -> PanelState {
    store.panel_state(updater.status())
}

#[tauri::command]
pub async fn refresh(app: AppHandle) {
    app.state::<Store>().refresh(&app).await;
}

/// Checks Bionic now, and looks for a newer Mini Bionic.
pub fn check_now_in_background(app: &AppHandle) {
    spawn(app, |app| async move {
        app.state::<Store>().pulse(&app).await;
        app.state::<Updater>().check(&app).await;
    });
}

#[tauri::command]
pub fn check_now(app: AppHandle) {
    check_now_in_background(&app);
}

#[tauri::command]
pub fn restart_bionic(app: AppHandle) {
    spawn(&app, |app| async move {
        app.state::<Store>().restart_bionic(&app, "you asked").await
    });
}

#[tauri::command]
pub fn open_bionic(app: AppHandle, store: State<'_, Store>) {
    store.open_bionic();
    emit_state(&app);
}

#[tauri::command]
pub fn load_model(app: AppHandle, key: String) {
    spawn(&app, |app| async move {
        app.state::<Store>().load(&app, &key).await
    });
}

#[tauri::command]
pub fn eject_model(app: AppHandle, key: String, identifier: String) {
    spawn(&app, |app| async move {
        app.state::<Store>().eject(&app, &key, &identifier).await
    });
}

#[tauri::command]
pub fn reload_model(app: AppHandle, key: String, identifier: String) {
    spawn(&app, |app| async move {
        app.state::<Store>().reload(&app, &key, &identifier).await
    });
}

#[tauri::command]
pub fn toggle_pin(app: AppHandle, store: State<'_, Store>, key: String) {
    store.toggle_keep(&key);
    emit_state(&app);
}

#[tauri::command]
pub fn set_pulse(app: AppHandle, store: State<'_, Store>, enabled: bool, minutes: u32) {
    store.update_settings(|s| Settings {
        pulse_enabled: enabled,
        pulse_minutes: minutes,
        ..s
    });
    store.schedule_pulse(&app);
    emit_state(&app);
}

#[tauri::command]
pub async fn set_memory_limit(
    app: AppHandle,
    store: State<'_, Store>,
    gb: u32,
) -> Result<(), String> {
    store.set_memory_limit(&app, gb).await;
    Ok(())
}

#[tauri::command]
pub fn dismiss_message(app: AppHandle, store: State<'_, Store>) {
    store.dismiss_message();
    emit_state(&app);
}

#[tauri::command]
pub fn get_memory(sampler: State<'_, Mutex<sysinfo::System>>) -> Option<MemorySnapshot> {
    let mut system = sampler.lock().ok()?;
    Some(memory::snapshot(&mut system))
}

#[tauri::command]
pub fn get_launch_at_login(app: AppHandle) -> bool {
    app.autolaunch().is_enabled().unwrap_or(false)
}

#[tauri::command]
pub fn set_launch_at_login(app: AppHandle, enabled: bool) -> Result<bool, String> {
    let launcher = app.autolaunch();
    let result = if enabled {
        launcher.enable()
    } else {
        launcher.disable()
    };
    result.map_err(|e| format!("Couldn't change Open at login: {e}"))?;
    Ok(launcher.is_enabled().unwrap_or(enabled))
}

#[tauri::command]
pub fn install_update(app: AppHandle) {
    spawn(&app, |app| async move {
        app.state::<Updater>().install_now(&app).await
    });
}

#[tauri::command]
pub fn dismiss_update_failure(app: AppHandle, updater: State<'_, Updater>) {
    updater.dismiss_failure(&app);
}

#[tauri::command]
pub fn open_link(app: AppHandle, url: String) -> Result<(), String> {
    if !ALLOWED_LINKS
        .iter()
        .any(|allowed| url == *allowed || url.starts_with(&format!("{allowed}/")))
    {
        return Err("That link isn't one Mini Bionic opens.".into());
    }
    app.opener()
        .open_url(url, None::<&str>)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn fit_panel(app: AppHandle, height: f64) {
    windows::fit_panel(&app, height);
}

#[tauri::command]
pub fn open_panel(app: AppHandle) {
    windows::close_welcome(&app);
    windows::show_panel(&app, None);
}

#[tauri::command]
pub fn close_welcome(app: AppHandle) {
    windows::close_welcome(&app);
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WelcomeInfo {
    is_update: bool,
    version: String,
}

/// Was an earlier version seen before this welcome? Then it says "up to date", not "welcome".
#[tauri::command]
pub fn welcome_info(info: State<'_, WelcomeContext>) -> WelcomeInfo {
    WelcomeInfo {
        is_update: info.is_update,
        version: env!("CARGO_PKG_VERSION").to_string(),
    }
}

pub struct WelcomeContext {
    pub is_update: bool,
}

#[tauri::command]
pub fn quit(app: AppHandle) {
    app.exit(0);
}
