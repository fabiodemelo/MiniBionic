//! Finds, starts, stops and checks the Bionic desktop app on Windows and Linux.
use crate::client::lmstudio_home;
use crate::core::update::descendants;
#[cfg(windows)]
use crate::runner;
use serde::Deserialize;
#[cfg(not(windows))]
use std::ffi::OsStr;
use std::path::{Path, PathBuf};
use std::time::Duration;
use sysinfo::{Pid, Process, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

/// Bionic's own flag for starting in the background without a window.
const HIDDEN_FLAG: &str = "--run-as-service";
const QUIT_WAIT: Duration = Duration::from_secs(20);
const AFTER_QUIT_PAUSE: Duration = Duration::from_secs(2);

/// Bionic's processes right now: the main one(s) and everything started under them
/// (helpers and the model engines), with their memory.
pub struct Snapshot {
    pub roots: Vec<u32>,
    pub tree: Vec<u32>,
    pub tree_bytes: u64,
    /// Where the running Bionic was started from, to start it again later.
    pub launch_path: Option<PathBuf>,
}

/// Scans the process list for Bionic. Only Bionic's own processes get their memory
/// and launch details read, so a refresh stays cheap.
pub fn snapshot(system: &mut System) -> Snapshot {
    let names = ProcessRefreshKind::nothing();
    #[cfg(not(windows))]
    let names = names.with_exe(UpdateKind::OnlyIfNotSet);
    system.refresh_processes_specifics(ProcessesToUpdate::All, true, names);
    let processes = system.processes();
    let is_bionic_pid = |pid: &Pid| processes.get(pid).is_some_and(is_bionic);
    let roots: Vec<u32> = processes
        .iter()
        .filter(|(_, p)| is_bionic(p) && !p.parent().is_some_and(|parent| is_bionic_pid(&parent)))
        .map(|(pid, _)| pid.as_u32())
        .collect();
    if roots.is_empty() {
        return Snapshot {
            roots,
            tree: Vec::new(),
            tree_bytes: 0,
            launch_path: None,
        };
    }
    let table: Vec<(u32, u32)> = processes
        .iter()
        .filter_map(|(pid, p)| Some((pid.as_u32(), p.parent()?.as_u32())))
        .collect();
    let tree = descendants(&roots, &table);

    let tree_pids: Vec<Pid> = tree.iter().map(|pid| Pid::from_u32(*pid)).collect();
    system.refresh_processes_specifics(
        ProcessesToUpdate::Some(&tree_pids),
        false,
        ProcessRefreshKind::nothing().with_memory(),
    );
    let root_pid = [Pid::from_u32(roots[0])];
    system.refresh_processes_specifics(
        ProcessesToUpdate::Some(&root_pid),
        false,
        ProcessRefreshKind::nothing()
            .with_exe(UpdateKind::OnlyIfNotSet)
            .with_environ(UpdateKind::OnlyIfNotSet),
    );
    let processes = system.processes();
    let tree_bytes = tree_pids
        .iter()
        .filter_map(|pid| processes.get(pid))
        .map(Process::memory)
        .sum();
    let launch_path = processes.get(&root_pid[0]).and_then(launch_path_of);
    Snapshot {
        roots,
        tree,
        tree_bytes,
        launch_path,
    }
}

pub fn is_running() -> bool {
    !snapshot(&mut System::new()).roots.is_empty()
}

#[cfg(windows)]
fn is_bionic(process: &Process) -> bool {
    process.name().eq_ignore_ascii_case("Bionic.exe")
}

/// The .deb installs /opt/Bionic/bionic; the AppImage runs the same binary from a
/// temporary mount, so the executable's file name is what both have in common.
#[cfg(not(windows))]
fn is_bionic(process: &Process) -> bool {
    let exe_name = process.exe().and_then(Path::file_name);
    exe_name == Some(OsStr::new(linux::EXECUTABLE))
        || process.name() == OsStr::new(linux::EXECUTABLE)
}

/// For an AppImage the running binary lives in a temporary mount that is gone after
/// it quits; the AppImage file itself is in its APPIMAGE environment variable.
fn launch_path_of(process: &Process) -> Option<PathBuf> {
    let appimage = process
        .environ()
        .iter()
        .find_map(|entry| entry.to_str()?.strip_prefix("APPIMAGE=").map(PathBuf::from));
    appimage
        .or_else(|| process.exe().map(Path::to_path_buf))
        .filter(|p| p.exists())
}

#[derive(Deserialize)]
struct InstallLocation {
    path: Option<PathBuf>,
}

/// Where Bionic can be started from: the last place it was seen running, the path it
/// records itself, then the usual install locations.
pub fn find_executable(remembered: Option<&Path>) -> Option<PathBuf> {
    let recorded = std::fs::read_to_string(
        lmstudio_home()
            .join("apps")
            .join("bionic")
            .join(".internal")
            .join("app-install-location.json"),
    )
    .ok()
    .and_then(|text| serde_json::from_str::<InstallLocation>(&text).ok())
    .and_then(|location| location.path);
    remembered
        .map(Path::to_path_buf)
        .into_iter()
        .chain(recorded)
        .chain(default_locations())
        .find(|path| path.is_file())
}

#[cfg(windows)]
fn default_locations() -> Vec<PathBuf> {
    let mut paths = Vec::new();
    if let Some(local) = dirs::data_local_dir() {
        paths.push(local.join("Programs").join("Bionic").join("Bionic.exe"));
    }
    for key in ["ProgramFiles", "ProgramW6432"] {
        if let Some(folder) = std::env::var_os(key) {
            paths.push(PathBuf::from(folder).join("Bionic").join("Bionic.exe"));
        }
    }
    paths
}

#[cfg(not(windows))]
fn default_locations() -> Vec<PathBuf> {
    let mut paths = vec![PathBuf::from(linux::DEB_PATH)];
    let home = dirs::home_dir().unwrap_or_default();
    for folder in [
        "Applications",
        "Downloads",
        ".local/bin",
        "Desktop",
        "AppImages",
    ] {
        paths.extend(linux::appimages_in(&home.join(folder)));
    }
    paths
}

#[cfg(not(windows))]
mod linux {
    use std::path::{Path, PathBuf};

    pub const EXECUTABLE: &str = "bionic";
    pub const DEB_PATH: &str = "/opt/Bionic/bionic";

    /// "Bionic-1.2.6-2-x64.AppImage" files in a folder, newest version name last.
    pub fn appimages_in(folder: &Path) -> Vec<PathBuf> {
        let Ok(entries) = std::fs::read_dir(folder) else {
            return Vec::new();
        };
        let mut found: Vec<PathBuf> = entries
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| {
                let name = p.file_name().and_then(|n| n.to_str()).unwrap_or("");
                name.to_lowercase().starts_with("bionic") && name.ends_with(".AppImage")
            })
            .collect();
        found.sort();
        found.reverse();
        found
    }
}

/// Opens Bionic. Pulse restarts keep it in the background; only "Open Bionic" shows it.
pub fn launch(executable: &Path, show: bool) -> Result<(), String> {
    let mut command = std::process::Command::new(executable);
    if !show {
        command.arg(HIDDEN_FLAG);
    }
    if let Some(folder) = executable.parent() {
        command.current_dir(folder);
    }
    command
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null());
    detach(&mut command);
    command
        .spawn()
        .map(|_| ())
        .map_err(|e| format!("couldn't start Bionic: {e}"))
}

#[cfg(windows)]
fn detach(command: &mut std::process::Command) {
    use std::os::windows::process::CommandExt;
    const DETACHED_PROCESS: u32 = 0x0000_0008;
    const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
    command.creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP);
}

/// Its own session, so Bionic keeps running if Mini Bionic quits.
#[cfg(not(windows))]
fn detach(command: &mut std::process::Command) {
    use std::os::unix::process::CommandExt;
    command.process_group(0);
}

/// Asks Bionic to quit, force-quits it if it hangs, then opens it again in the background.
pub async fn restart(executable: &Path) -> Result<(), String> {
    let roots = snapshot(&mut System::new()).roots;
    ask_to_quit(&roots).await;
    let deadline = tokio::time::Instant::now() + QUIT_WAIT;
    while is_running() && tokio::time::Instant::now() < deadline {
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
    if is_running() {
        force_quit().await;
    }
    tokio::time::sleep(AFTER_QUIT_PAUSE).await;
    launch(executable, false)
}

#[cfg(windows)]
async fn ask_to_quit(roots: &[u32]) {
    for pid in roots {
        let pid = pid.to_string();
        let _ = runner::run(
            Path::new("taskkill"),
            &["/PID", &pid, "/T"],
            &[],
            Duration::from_secs(10),
        )
        .await;
    }
}

#[cfg(windows)]
async fn force_quit() {
    let _ = runner::run(
        Path::new("taskkill"),
        &["/IM", "Bionic.exe", "/T", "/F"],
        &[],
        Duration::from_secs(10),
    )
    .await;
}

#[cfg(not(windows))]
async fn ask_to_quit(roots: &[u32]) {
    let system = System::new_all();
    for pid in roots {
        if let Some(process) = system.process(Pid::from_u32(*pid)) {
            process.kill_with(sysinfo::Signal::Term);
        }
    }
}

#[cfg(not(windows))]
async fn force_quit() {
    let mut system = System::new();
    let snapshot = snapshot(&mut system);
    for pid in snapshot.tree {
        if let Some(process) = system.process(Pid::from_u32(pid)) {
            process.kill();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_remembered_path_that_exists_comes_first() {
        let dir = tempfile::tempdir().unwrap();
        let exe = dir.path().join(if cfg!(windows) {
            "Bionic.exe"
        } else {
            "bionic"
        });
        std::fs::write(&exe, "").unwrap();
        assert_eq!(find_executable(Some(&exe)), Some(exe));
    }

    #[test]
    fn a_remembered_path_that_is_gone_is_skipped() {
        let gone = PathBuf::from("/no/such/Bionic");
        assert_ne!(find_executable(Some(&gone)), Some(gone));
    }

    #[cfg(not(windows))]
    #[test]
    fn finds_bionic_appimages_newest_name_first() {
        let dir = tempfile::tempdir().unwrap();
        for name in [
            "Bionic-1.2.5-1-x64.AppImage",
            "Bionic-1.2.6-2-x64.AppImage",
            "Other.AppImage",
            "bionic.txt",
        ] {
            std::fs::write(dir.path().join(name), "").unwrap();
        }
        let names: Vec<String> = linux::appimages_in(dir.path())
            .iter()
            .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        assert_eq!(
            names,
            ["Bionic-1.2.6-2-x64.AppImage", "Bionic-1.2.5-1-x64.AppImage"]
        );
    }

    #[test]
    fn snapshot_of_this_machine_does_not_panic() {
        let snapshot = snapshot(&mut System::new());
        assert!(snapshot.tree.len() >= snapshot.roots.len());
    }
}
