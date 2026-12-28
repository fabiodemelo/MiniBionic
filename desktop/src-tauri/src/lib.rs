//! Mini Bionic for Windows and Linux: a tray companion that keeps Bionic running
//! and shows its local models at a glance.
pub mod core;
pub mod icon;
pub mod settings;

mod activity_log;
mod bionic_app;
mod client;
mod commands;
mod memory;
mod runner;
mod store;
mod tray;
mod updater;
mod windows;

use crate::commands::WelcomeContext;
use crate::settings::Settings;
use crate::store::{Store, REFRESH_EVERY};
use crate::updater::Updater;
use std::sync::Mutex;
use tauri::{AppHandle, Manager, RunEvent, WindowEvent};

pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            windows::show_panel(app, None)
        }))
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_autostart::init(
            tauri_plugin_autostart::MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(tauri_plugin_opener::init())
        .setup(|app| {
            setup(app.handle())?;
            Ok(())
        })
        .on_window_event(|window, event| {
            if window.label() != windows::PANEL {
                return;
            }
            match event {
                WindowEvent::Focused(false) => {
                    let _ = window.hide();
                    windows::panel_hidden(window.app_handle());
                }
                WindowEvent::CloseRequested { api, .. } => {
                    api.prevent_close();
                    let _ = window.hide();
                }
                _ => {}
            }
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_state,
            commands::refresh,
            commands::check_now,
            commands::restart_bionic,
            commands::open_bionic,
            commands::load_model,
            commands::eject_model,
            commands::reload_model,
            commands::toggle_pin,
            commands::set_pulse,
            commands::set_memory_limit,
            commands::dismiss_message,
            commands::get_memory,
            commands::get_launch_at_login,
            commands::set_launch_at_login,
            commands::install_update,
            commands::dismiss_update_failure,
            commands::open_link,
            commands::fit_panel,
            commands::open_panel,
            commands::close_welcome,
            commands::welcome_info,
            commands::quit,
        ])
        .build(tauri::generate_context!());
    match app {
        // A tray app keeps running with no windows open; only Quit ends it.
        Ok(app) => app.run(|_, event| {
            if let RunEvent::ExitRequested {
                code: None, api, ..
            } = event
            {
                api.prevent_exit();
            }
        }),
        Err(error) => {
            eprintln!("Mini Bionic couldn't start: {error}");
            std::process::exit(1);
        }
    }
}

fn setup(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let paths = app.path();
    activity_log::init(paths.app_log_dir()?.join("MiniBionic.log"));
    let store = Store::new(paths.app_config_dir()?.join("settings.json"));
    let version = env!("CARGO_PKG_VERSION");
    let last_seen = store.settings().last_seen_version;
    let is_new_version = last_seen.as_deref() != Some(version);
    app.manage(WelcomeContext {
        is_update: last_seen.is_some(),
    });
    app.manage(store);
    app.manage(Updater::new());
    app.manage(windows::Placement::default());
    app.manage(Mutex::new(sysinfo::System::new()));

    tray::create(app)?;
    app.state::<Store>().schedule_pulse(app);
    start_refreshing(app);
    updater::start(app);
    if is_new_version {
        app.state::<Store>().update_settings(|s| Settings {
            last_seen_version: Some(version.to_string()),
            ..s
        });
        windows::show_welcome(app, windows::WelcomeMode::Welcome);
    }
    activity_log::write(&format!("started {version}"));
    Ok(())
}

fn start_refreshing(app: &AppHandle) {
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        loop {
            app.state::<Store>().refresh(&app).await;
            tokio::time::sleep(REFRESH_EVERY).await;
        }
    });
}
