# Mini Bionic for Windows and Linux

The Windows and Linux version of Mini Bionic, built with [Tauri 2](https://tauri.app): a Rust core and a small HTML/JS panel. The macOS app (Swift) lives at the top of this repo; this folder is separate and shares only the behaviour.

## Layout

| Path | What it is |
|---|---|
| `src-tauri/src/core/` | Pure logic ported from `Sources/MiniBionicCore`: `lms` JSON, token stats from server logs, log tailing, pulse policy, versions, process tree. Tested without Bionic. |
| `src-tauri/src/bionic_app.rs` | Finds, starts, restarts and watches Bionic on Windows and Linux. |
| `src-tauri/src/store.rs` | Panel state, refresh loop and pulse check. |
| `src-tauri/src/tray.rs`, `icon.rs` | Tray icon (drawn in code, animated) and its menu. |
| `src-tauri/src/updater.rs` | In-app updates from this repo's latest GitHub release. |
| `ui/` | Panel and welcome window. No bundler: plain HTML, CSS and JS. |

## Where Bionic lives

Checked on GitHub's Windows and Ubuntu runners with Bionic 1.2.6:

| | Windows | Linux |
|---|---|---|
| App | `%LOCALAPPDATA%\Programs\Bionic\Bionic.exe` | `/opt/Bionic/bionic` (.deb) or a `Bionic-*.AppImage` |
| Process | `Bionic.exe` | `bionic` |
| `lms` | `%USERPROFILE%\.lmstudio\bin\lms.exe` | `~/.lmstudio/bin/lms` |
| Server logs | `%USERPROFILE%\.lmstudio\apps\bionic\server-logs\` | `~/.lmstudio/apps/bionic/server-logs/` |

`lms ps --json` and `lms ls --json` print the same JSON as on macOS. Bionic also writes its own path to `~/.lmstudio/apps/bionic/.internal/app-install-location.json`, and Mini Bionic remembers where it last saw Bionic running (for an AppImage, the AppImage file). Pulse restarts start Bionic with its own `--run-as-service` flag, so it comes back in the background without a window.

## Build and test

Needs Rust (stable), Node 20+, and on Linux: `libwebkit2gtk-4.1-dev libayatana-appindicator3-dev librsvg2-dev patchelf`.

```bash
cd desktop
npm ci
npm test            # Rust unit tests
npx tauri build     # installer for the OS you're on
```

The app icon is drawn in code. To redraw it: `cargo run --manifest-path src-tauri/Cargo.toml --example make_icons`, then `npx tauri icon src-tauri/icons/app-icon.png -o src-tauri/icons` (delete the android, ios and Store sizes it adds).

## Releases and updates

`.github/workflows/desktop.yml` tests on Linux and Windows, builds Windows x64 (NSIS + MSI), Windows ARM64 (NSIS), Linux x64 and ARM64 (AppImage + .deb), then smoke-tests the x64 builds next to the real Bionic. Pushing a `v*` tag, running the workflow by hand with "release", or a commit message containing `[draft-release]` attaches the builds and `latest.json` to a **draft** release for the version in `src-tauri/tauri.conf.json`.

Updates are signed with the Mini Bionic update key. The public key is in `tauri.conf.json`; the private key and its password are the repo secrets `TAURI_SIGNING_PRIVATE_KEY` and `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`. Without them no update can be shipped to existing installs, so keep a backup.

The Mac app reads the same `releases/latest` and takes the first `.dmg`, and the Mac install link points at `releases/latest/download/MiniBionic.dmg`. So every published release must also carry the Mac disk image, and all three platforms share one version number.

Windows builds are not code-signed yet, so Windows SmartScreen warns on first run.
