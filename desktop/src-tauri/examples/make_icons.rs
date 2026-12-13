//! Draws the app icon in code and saves it as icons/app-icon.png.
//! Then `npx tauri icon src-tauri/icons/app-icon.png -o src-tauri/icons` makes the sizes.
fn main() {
    let out = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("icons")
        .join("app-icon.png");
    std::fs::write(&out, mini_bionic_lib::icon::app_icon_png(1024)).expect("write icon");
    println!("wrote {}", out.display());
}
