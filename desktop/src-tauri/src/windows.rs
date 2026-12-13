//! The tray panel (a borderless window that opens next to the tray icon and hides when
//! it loses focus) and the welcome window (first run, after updates, during an update).
use crate::store::emit_state;
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::{
    AppHandle, Emitter, LogicalSize, Manager, PhysicalPosition, WebviewUrl, WebviewWindowBuilder,
};

pub const PANEL: &str = "panel";
pub const WELCOME: &str = "welcome";
const PANEL_WIDTH: f64 = 380.0;
const PANEL_MAX_HEIGHT: f64 = 900.0;
/// Gap between the panel and the taskbar / top bar, in physical pixels.
const MARGIN: f64 = 10.0;
/// A click on the tray icon right after the panel hid (because that click took its
/// focus) should not reopen it.
const REOPEN_GUARD: Duration = Duration::from_millis(300);

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Default)]
pub struct Placement {
    anchor: Mutex<Option<Rect>>,
    hidden_at: Mutex<Option<Instant>>,
}

/// Where the panel goes: centred on the tray icon, above it when the taskbar is at
/// the bottom of the screen and below it otherwise, always inside the work area.
/// With no icon position (Linux, or opened from the menu) it goes in the corner
/// next to where the tray usually is.
pub fn place(panel: (f64, f64), anchor: Option<Rect>, work: Rect, tray_at_top: bool) -> (f64, f64) {
    let (width, height) = panel;
    let (x, y) = match anchor {
        Some(icon) => {
            let x = icon.x + icon.width / 2.0 - width / 2.0;
            let icon_in_lower_half = icon.y + icon.height / 2.0 > work.y + work.height / 2.0;
            let y = if icon_in_lower_half {
                icon.y - height - MARGIN
            } else {
                icon.y + icon.height + MARGIN
            };
            (x, y)
        }
        None if tray_at_top => (work.x + work.width - width - MARGIN, work.y + MARGIN),
        None => (
            work.x + work.width - width - MARGIN,
            work.y + work.height - height - MARGIN,
        ),
    };
    let max_x = (work.x + work.width - width - MARGIN).max(work.x);
    let max_y = (work.y + work.height - height - MARGIN).max(work.y);
    let min_x = (work.x + MARGIN).min(max_x);
    (x.clamp(min_x, max_x), y.clamp(work.y, max_y))
}

fn panel_window(app: &AppHandle) -> Option<tauri::WebviewWindow> {
    app.get_webview_window(PANEL)
}

pub fn toggle_panel(app: &AppHandle, anchor: Option<Rect>) {
    let Some(window) = panel_window(app) else {
        return;
    };
    if window.is_visible().unwrap_or(false) {
        let _ = window.hide();
        return;
    }
    let placement = app.state::<Placement>();
    let just_hidden = placement
        .hidden_at
        .lock()
        .ok()
        .and_then(|t| *t)
        .is_some_and(|t| t.elapsed() < REOPEN_GUARD);
    if just_hidden {
        return;
    }
    show_panel(app, anchor);
}

pub fn show_panel(app: &AppHandle, anchor: Option<Rect>) {
    let Some(window) = panel_window(app) else {
        return;
    };
    if let Ok(mut stored) = app.state::<Placement>().anchor.lock() {
        *stored = anchor;
    }
    reposition(app);
    let _ = window.show();
    let _ = window.set_focus();
    let _ = app.emit_to(PANEL, "panel-shown", ());
    let handle = app.clone();
    tauri::async_runtime::spawn(async move {
        handle.state::<crate::store::Store>().refresh(&handle).await;
    });
}

pub fn panel_hidden(app: &AppHandle) {
    if let Ok(mut hidden) = app.state::<Placement>().hidden_at.lock() {
        *hidden = Some(Instant::now());
    }
}

/// The panel tells us how tall its content is; the window follows.
pub fn fit_panel(app: &AppHandle, content_height: f64) {
    let Some(window) = panel_window(app) else {
        return;
    };
    let height = content_height.clamp(200.0, PANEL_MAX_HEIGHT);
    let _ = window.set_size(LogicalSize::new(PANEL_WIDTH, height));
    reposition(app);
}

fn reposition(app: &AppHandle) {
    let Some(window) = panel_window(app) else {
        return;
    };
    let anchor = app.state::<Placement>().anchor.lock().ok().and_then(|a| *a);
    let monitor = anchor
        .and_then(|a| app.monitor_from_point(a.x, a.y).ok().flatten())
        .or_else(|| window.current_monitor().ok().flatten())
        .or_else(|| app.primary_monitor().ok().flatten());
    let (Some(monitor), Ok(size)) = (monitor, window.outer_size()) else {
        return;
    };
    let area = monitor.work_area();
    let work = Rect {
        x: f64::from(area.position.x),
        y: f64::from(area.position.y),
        width: f64::from(area.size.width),
        height: f64::from(area.size.height),
    };
    let (x, y) = place(
        (f64::from(size.width), f64::from(size.height)),
        anchor,
        work,
        cfg!(not(windows)),
    );
    let _ = window.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32));
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WelcomeMode {
    Welcome,
    Updating,
}

impl WelcomeMode {
    fn name(self) -> &'static str {
        match self {
            Self::Welcome => "welcome",
            Self::Updating => "updating",
        }
    }
}

/// Opens (or reuses) the welcome window in the given mode.
pub fn show_welcome(app: &AppHandle, mode: WelcomeMode) {
    if let Some(panel) = panel_window(app) {
        let _ = panel.hide();
    }
    if let Some(window) = app.get_webview_window(WELCOME) {
        let _ = app.emit_to(WELCOME, "welcome-mode", mode.name());
        let _ = window.show();
        let _ = window.set_focus();
        emit_state(app);
        return;
    }
    let url = WebviewUrl::App(format!("welcome.html?mode={}", mode.name()).into());
    let built = WebviewWindowBuilder::new(app, WELCOME, url)
        .title("Mini Bionic")
        .inner_size(400.0, 470.0)
        .resizable(false)
        .maximizable(false)
        .minimizable(false)
        .center()
        .always_on_top(true)
        .focused(true)
        .build();
    if let Err(error) = built {
        crate::activity_log::write(&format!("couldn't open the welcome window: {error}"));
    }
}

pub fn close_welcome(app: &AppHandle) {
    if let Some(window) = app.get_webview_window(WELCOME) {
        let _ = window.close();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCREEN: Rect = Rect {
        x: 0.0,
        y: 0.0,
        width: 1920.0,
        height: 1040.0,
    };

    #[test]
    fn opens_above_an_icon_on_a_bottom_taskbar_centred_on_it() {
        let icon = Rect {
            x: 1700.0,
            y: 1045.0,
            width: 24.0,
            height: 30.0,
        };
        let (x, y) = place((380.0, 600.0), Some(icon), SCREEN, false);
        assert_eq!(x, 1700.0 + 12.0 - 190.0);
        // The taskbar is below the work area, so the panel sits just above it.
        assert_eq!(y, 1040.0 - 600.0 - MARGIN);
    }

    #[test]
    fn stays_inside_the_screen_when_the_icon_is_at_the_far_right() {
        let icon = Rect {
            x: 1900.0,
            y: 1045.0,
            width: 24.0,
            height: 30.0,
        };
        let (x, _) = place((380.0, 600.0), Some(icon), SCREEN, false);
        assert_eq!(x, 1920.0 - 380.0 - MARGIN);
    }

    #[test]
    fn opens_below_an_icon_on_a_top_bar() {
        let work = Rect {
            x: 0.0,
            y: 32.0,
            width: 1920.0,
            height: 1048.0,
        };
        let icon = Rect {
            x: 1800.0,
            y: 4.0,
            width: 24.0,
            height: 24.0,
        };
        let (_, y) = place((380.0, 600.0), Some(icon), work, true);
        assert_eq!(y, 4.0 + 24.0 + MARGIN);
    }

    #[test]
    fn without_an_icon_goes_top_right_on_linux_and_bottom_right_on_windows() {
        assert_eq!(
            place((380.0, 600.0), None, SCREEN, true),
            (1920.0 - 380.0 - MARGIN, MARGIN)
        );
        assert_eq!(
            place((380.0, 600.0), None, SCREEN, false),
            (1920.0 - 380.0 - MARGIN, 1040.0 - 600.0 - MARGIN)
        );
    }

    #[test]
    fn a_panel_taller_than_the_screen_starts_at_the_top() {
        let (_, y) = place((380.0, 2000.0), None, SCREEN, false);
        assert_eq!(y, 0.0);
    }

    #[test]
    fn works_on_a_second_monitor_to_the_left() {
        let work = Rect {
            x: -1920.0,
            y: 0.0,
            width: 1920.0,
            height: 1040.0,
        };
        let icon = Rect {
            x: -100.0,
            y: 1045.0,
            width: 24.0,
            height: 30.0,
        };
        let (x, _) = place((380.0, 600.0), Some(icon), work, false);
        assert!(x >= -1920.0 && x + 380.0 <= 0.0);
    }
}
