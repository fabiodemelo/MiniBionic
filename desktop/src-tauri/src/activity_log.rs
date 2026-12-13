//! Appends to MiniBionic.log in the app's log folder so restarts can be checked later.
use std::io::Write;
use std::path::PathBuf;
use std::sync::OnceLock;

static LOG_PATH: OnceLock<PathBuf> = OnceLock::new();

pub fn init(path: PathBuf) {
    if let Some(folder) = path.parent() {
        let _ = std::fs::create_dir_all(folder);
    }
    let _ = LOG_PATH.set(path);
}

pub fn write(line: &str) {
    let Some(path) = LOG_PATH.get() else { return };
    let stamp = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S%:z");
    let result = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
        .and_then(|mut file| writeln!(file, "{stamp} {line}"));
    if let Err(error) = result {
        eprintln!("Mini Bionic: couldn't write {}: {error}", path.display());
    }
}
