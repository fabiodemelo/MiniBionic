//! The tray icon, its animation and its menu.
//!
//! Windows: left click opens the panel next to the icon, right click shows the menu.
//! Linux: tray icons only show a menu (no click events), so the menu's first item opens the panel.
use crate::icon::{self, TRAY_PIXELS};
use crate::store::Store;
use crate::windows::{self, Rect};
use std::time::{Duration, Instant};
use tauri::image::Image;
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager};

/// Linux trays write each frame to a file, so they animate more slowly.
const FRAMES_PER_SECOND: f64 = if cfg!(windows) { 10.0 } else { 4.0 };
const SPINNER_FRAMES: usize = 12;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Mode {
    Running,
    Working,
    Down,
}

impl Mode {
    fn tooltip(self) -> &'static str {
        match self {
            Self::Running => "Mini Bionic: Bionic is running",
            Self::Working => "Mini Bionic: a model is working",
            Self::Down => "Mini Bionic: Bionic is down",
        }
    }
}

struct Frames {
    running: Vec<Image<'static>>,
    working: Vec<Image<'static>>,
    down: Vec<Image<'static>>,
}

fn images(frames: Vec<Vec<u8>>) -> Vec<Image<'static>> {
    frames
        .into_iter()
        .map(|rgba| Image::new_owned(rgba, TRAY_PIXELS, TRAY_PIXELS))
        .collect()
}

pub fn create(app: &AppHandle) -> tauri::Result<()> {
    let open = MenuItem::with_id(app, "open", "Open Mini Bionic", true, None::<&str>)?;
    let check = MenuItem::with_id(app, "check", "Check now", true, None::<&str>)?;
    let bionic = MenuItem::with_id(app, "bionic", "Open Bionic", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Mini Bionic", true, None::<&str>)?;
    let separator = PredefinedMenuItem::separator(app)?;
    let menu = Menu::with_items(app, &[&open, &check, &bionic, &separator, &quit])?;

    let frames = Frames {
        running: images(icon::RUNNING.frames(FRAMES_PER_SECOND)),
        working: images(icon::working_frames(SPINNER_FRAMES)),
        down: images(icon::DOWN.frames(FRAMES_PER_SECOND)),
    };
    let tray = TrayIconBuilder::with_id("main")
        .icon(frames.running[0].clone())
        .tooltip(Mode::Running.tooltip())
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "open" => windows::show_panel(app, None),
            "check" => crate::commands::check_now_in_background(app),
            "bionic" => app.state::<Store>().open_bionic(),
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                rect,
                ..
            } = event
            {
                let position = rect.position.to_physical::<f64>(1.0);
                let size = rect.size.to_physical::<f64>(1.0);
                let anchor = Rect {
                    x: position.x,
                    y: position.y,
                    width: size.width,
                    height: size.height,
                };
                windows::toggle_panel(tray.app_handle(), Some(anchor));
            }
        })
        .build(app)?;
    animate(app.clone(), tray, frames);
    Ok(())
}

/// Swaps in a new frame a few times a second: fading while Bionic runs or is down,
/// a turning arc while a model works.
fn animate(app: AppHandle, tray: TrayIcon, frames: Frames) {
    std::thread::spawn(move || {
        let started = Instant::now();
        let tick = Duration::from_secs_f64(1.0 / FRAMES_PER_SECOND);
        let mut shown: Option<(Mode, usize)> = None;
        loop {
            std::thread::sleep(tick);
            let store = app.state::<Store>();
            let mode = if !store.is_healthy() {
                Mode::Down
            } else if store.is_busy() {
                Mode::Working
            } else {
                Mode::Running
            };
            let elapsed = started.elapsed().as_secs_f64();
            let (list, period) = match mode {
                Mode::Running => (&frames.running, icon::RUNNING.period),
                Mode::Down => (&frames.down, icon::DOWN.period),
                Mode::Working => (&frames.working, SPINNER_FRAMES as f64 / FRAMES_PER_SECOND),
            };
            let index = frame_index(elapsed, period, list.len());
            if shown == Some((mode, index)) {
                continue;
            }
            if shown.map(|(m, _)| m) != Some(mode) {
                let _ = tray.set_tooltip(Some(mode.tooltip()));
            }
            shown = Some((mode, index));
            let _ = tray.set_icon(Some(list[index].clone()));
        }
    });
}

fn frame_index(elapsed: f64, period: f64, count: usize) -> usize {
    let position = (elapsed % period) / period;
    ((position * count as f64) as usize).min(count.saturating_sub(1))
}

#[cfg(test)]
mod tests {
    use super::frame_index;

    #[test]
    fn frame_index_wraps_with_the_period() {
        assert_eq!(frame_index(0.0, 3.0, 30), 0);
        assert_eq!(frame_index(1.5, 3.0, 30), 15);
        assert_eq!(frame_index(3.0, 3.0, 30), 0);
        assert_eq!(frame_index(2.999, 3.0, 30), 29);
    }
}
