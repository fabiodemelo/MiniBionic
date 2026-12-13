//! The tray icon: Bionic's shape (a rounded square with three equal bars cut out),
//! redrawn in code and filled with a color. No Element Labs image files are used.
use tiny_skia::{
    BlendMode, Color, FillRule, GradientStop, LineCap, LinearGradient, Paint, PathBuilder, Pixmap,
    Point, Rect, SpreadMode, Stroke, Transform,
};

/// Tray icons are drawn at 32 px and scaled down by the OS where needed.
pub const TRAY_PIXELS: u32 = 32;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rgb(pub f32, pub f32, pub f32);

impl Rgb {
    fn blend(self, other: Rgb, t: f32) -> Rgb {
        Rgb(
            self.0 + (other.0 - self.0) * t,
            self.1 + (other.1 - self.1) * t,
            self.2 + (other.2 - self.2) * t,
        )
    }

    fn color(self, alpha: f32) -> Color {
        Color::from_rgba(self.0, self.1, self.2, alpha).unwrap_or(Color::BLACK)
    }

    /// "#73c7ff" for the web panel.
    pub fn hex(self) -> String {
        let byte = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
        format!(
            "#{:02x}{:02x}{:02x}",
            byte(self.0),
            byte(self.1),
            byte(self.2)
        )
    }
}

/// Fades between two colors: light blue ↔ light green while Bionic runs,
/// red ↔ pink (slower) when it doesn't.
#[derive(Debug, Clone, Copy)]
pub struct Fade {
    pub from: Rgb,
    pub to: Rgb,
    /// Seconds for one full there-and-back cycle.
    pub period: f64,
}

pub const LIGHT_BLUE: Rgb = Rgb(0.45, 0.78, 1.00);
pub const LIGHT_GREEN: Rgb = Rgb(0.50, 0.92, 0.62);
pub const RUNNING: Fade = Fade {
    from: LIGHT_BLUE,
    to: LIGHT_GREEN,
    period: 3.0,
};
pub const DOWN: Fade = Fade {
    from: Rgb(0.95, 0.22, 0.22),
    to: Rgb(1.00, 0.62, 0.78),
    period: 6.0,
};

impl Fade {
    pub fn color_at(&self, seconds: f64) -> Rgb {
        let phase = (1.0 - (2.0 * std::f64::consts::PI * seconds / self.period).cos()) / 2.0;
        self.from.blend(self.to, phase as f32)
    }

    /// One frame per step over a full cycle.
    pub fn frames(&self, frames_per_second: f64) -> Vec<Vec<u8>> {
        let count = (self.period * frames_per_second).round().max(1.0) as usize;
        (0..count)
            .map(|step| square_icon(self.color_at(self.period * step as f64 / count as f64)))
            .collect()
    }
}

/// The rounded square with the three bars cut out, as straight RGBA.
pub fn square_icon(color: Rgb) -> Vec<u8> {
    let mut pixmap = Pixmap::new(TRAY_PIXELS, TRAY_PIXELS).expect("icon size");
    let scale = TRAY_PIXELS as f32 / 18.0;
    let paint = solid(color, 1.0);
    if let Some(square) = rounded_rect(
        1.5 * scale,
        1.5 * scale,
        15.0 * scale,
        15.0 * scale,
        3.6 * scale,
    ) {
        pixmap.fill_path(
            &square,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }
    let mut cut = solid(color, 1.0);
    cut.blend_mode = BlendMode::DestinationOut;
    for top in [5.3, 8.15, 11.0] {
        if let Some(bar) = rounded_rect(
            5.0 * scale,
            top * scale,
            8.0 * scale,
            1.7 * scale,
            0.85 * scale,
        ) {
            pixmap.fill_path(&bar, &cut, FillRule::Winding, Transform::identity(), None);
        }
    }
    straight_rgba(&pixmap)
}

/// "A model is working": a faint ring with a bright arc that `angle` (radians) turns,
/// around the three bars.
pub fn working_icon(angle: f32) -> Vec<u8> {
    let mut pixmap = Pixmap::new(TRAY_PIXELS, TRAY_PIXELS).expect("icon size");
    let size = TRAY_PIXELS as f32;
    let center = size / 2.0;
    let radius = size * 0.40;
    let width = size * 0.11;
    let stroke = Stroke {
        width,
        line_cap: LineCap::Round,
        ..Stroke::default()
    };
    if let Some(ring) = arc(center, radius, 0.0, std::f32::consts::TAU) {
        pixmap.stroke_path(
            &ring,
            &solid(LIGHT_BLUE, 0.30),
            &stroke,
            Transform::identity(),
            None,
        );
    }
    if let Some(bright) = arc(center, radius, angle, 140f32.to_radians()) {
        pixmap.stroke_path(
            &bright,
            &solid(LIGHT_BLUE, 1.0),
            &stroke,
            Transform::identity(),
            None,
        );
    }
    let (bar_w, bar_h) = (size * 0.36, size * 0.085);
    for row in [-1.0f32, 0.0, 1.0] {
        let top = center - bar_h / 2.0 + row * size * 0.15;
        if let Some(bar) = rounded_rect(center - bar_w / 2.0, top, bar_w, bar_h, bar_h / 2.0) {
            pixmap.fill_path(
                &bar,
                &solid(LIGHT_BLUE, 1.0),
                FillRule::Winding,
                Transform::identity(),
                None,
            );
        }
    }
    straight_rgba(&pixmap)
}

pub fn working_frames(count: usize) -> Vec<Vec<u8>> {
    (0..count)
        .map(|step| working_icon(std::f32::consts::TAU * step as f32 / count as f32))
        .collect()
}

/// The installer / window icon: the tray shape, large, on a blue-to-green tile.
pub fn app_icon_png(pixels: u32) -> Vec<u8> {
    let mut pixmap = Pixmap::new(pixels, pixels).expect("icon size");
    let size = pixels as f32;
    let (x, w) = (size * 0.1, size * 0.8);
    let gradient = LinearGradient::new(
        Point::from_xy(x, x),
        Point::from_xy(x + w, x + w),
        vec![
            GradientStop::new(0.0, LIGHT_BLUE.color(1.0)),
            GradientStop::new(1.0, LIGHT_GREEN.color(1.0)),
        ],
        SpreadMode::Pad,
        Transform::identity(),
    );
    let mut paint = Paint {
        anti_alias: true,
        ..Paint::default()
    };
    if let Some(shader) = gradient {
        paint.shader = shader;
    }
    if let Some(tile) = rounded_rect(x, x, w, w, size * 0.19) {
        pixmap.fill_path(
            &tile,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }
    let white = solid(Rgb(1.0, 1.0, 1.0), 1.0);
    let (bar_w, bar_h) = (w * 0.53, w * 0.113);
    for index in [-1.0f32, 0.0, 1.0] {
        let top = size / 2.0 - bar_h / 2.0 + index * w * 0.19;
        if let Some(bar) = rounded_rect((size - bar_w) / 2.0, top, bar_w, bar_h, bar_h / 2.0) {
            pixmap.fill_path(&bar, &white, FillRule::Winding, Transform::identity(), None);
        }
    }
    pixmap.encode_png().unwrap_or_default()
}

fn solid(color: Rgb, alpha: f32) -> Paint<'static> {
    let mut paint = Paint {
        anti_alias: true,
        ..Paint::default()
    };
    paint.set_color(color.color(alpha));
    paint
}

fn rounded_rect(x: f32, y: f32, w: f32, h: f32, r: f32) -> Option<tiny_skia::Path> {
    let r = r.min(w / 2.0).min(h / 2.0);
    // Cubic approximation of a quarter circle.
    let k = r * 0.552_284_8;
    let mut pb = PathBuilder::new();
    pb.move_to(x + r, y);
    pb.line_to(x + w - r, y);
    pb.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
    pb.line_to(x + w, y + h - r);
    pb.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
    pb.line_to(x + r, y + h);
    pb.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
    pb.line_to(x, y + r);
    pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    pb.close();
    let _ = Rect::from_xywh(x, y, w, h)?;
    pb.finish()
}

/// An arc as short line segments, starting at `start` and sweeping `sweep` radians.
fn arc(center: f32, radius: f32, start: f32, sweep: f32) -> Option<tiny_skia::Path> {
    const SEGMENTS: usize = 48;
    let mut pb = PathBuilder::new();
    for i in 0..=SEGMENTS {
        let a = start + sweep * i as f32 / SEGMENTS as f32;
        let (px, py) = (center + radius * a.cos(), center + radius * a.sin());
        if i == 0 {
            pb.move_to(px, py);
        } else {
            pb.line_to(px, py);
        }
    }
    pb.finish()
}

/// tiny-skia keeps premultiplied pixels; tray icons want straight RGBA.
fn straight_rgba(pixmap: &Pixmap) -> Vec<u8> {
    pixmap
        .pixels()
        .iter()
        .flat_map(|p| {
            let c = p.demultiply();
            [c.red(), c.green(), c.blue(), c.alpha()]
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn alpha_at(rgba: &[u8], x: u32, y: u32) -> u8 {
        rgba[((y * TRAY_PIXELS + x) * 4 + 3) as usize]
    }

    #[test]
    fn fade_starts_on_the_first_color_and_peaks_on_the_second_halfway() {
        assert_eq!(RUNNING.color_at(0.0), LIGHT_BLUE);
        let middle = RUNNING.color_at(RUNNING.period / 2.0);
        assert!((middle.1 - LIGHT_GREEN.1).abs() < 1e-4);
    }

    #[test]
    fn square_icon_is_filled_with_bars_cut_out() {
        let rgba = square_icon(LIGHT_BLUE);
        assert_eq!(rgba.len(), (TRAY_PIXELS * TRAY_PIXELS * 4) as usize);
        assert_eq!(alpha_at(&rgba, 0, 0), 0, "corner is transparent");
        assert_eq!(
            alpha_at(&rgba, 5, 16),
            255,
            "left edge of the square is solid"
        );
        let bar_row = ((5.3 + 0.85) * TRAY_PIXELS as f32 / 18.0) as u32;
        assert_eq!(alpha_at(&rgba, 16, bar_row), 0, "the top bar is cut out");
    }

    #[test]
    fn frame_counts_follow_the_period() {
        assert_eq!(RUNNING.frames(10.0).len(), 30);
        assert_eq!(DOWN.frames(4.0).len(), 24);
        assert_eq!(working_frames(12).len(), 12);
    }

    #[test]
    fn working_frames_differ_as_the_arc_turns() {
        let frames = working_frames(4);
        assert_ne!(frames[0], frames[1]);
    }

    #[test]
    fn app_icon_is_a_png() {
        assert!(app_icon_png(64).starts_with(&[0x89, b'P', b'N', b'G']));
    }

    #[test]
    fn hex_matches_the_mac_colors() {
        assert_eq!(LIGHT_BLUE.hex(), "#73c7ff");
    }
}
