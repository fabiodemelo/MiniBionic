# Mini Bionic

A small macOS menu bar app that keeps [Bionic](https://lmstudio.ai/bionic), LM Studio's agent app, running and shows its local models at a glance.

**[⬇ Download Mini Bionic for Mac (DMG)](https://github.com/fabiodemelo/MiniBionic/releases/latest/download/MiniBionic.dmg)**
· macOS 14 or later on Apple silicon (what Bionic runs on) · signed and notarized by Apple

![Mini Bionic in the menu bar of a MacBook Pro](docs/screenshots/macbook.png)

## Why we built this

The biggest reason: **there was no way to tell whether Bionic was still running.** Many people run their local models in Bionic but use them from other apps: an editor, a chat client, an agent, a script. Bionic works in the background, so when a reply stalled, you couldn't tell if the model was still thinking, if it had been unloaded, or if Bionic had quit. The only way to find out was to open the full Bionic window. Over and over, many times a day.

Now it's clear at a glance:

- **the menu bar icon tells you, all the time:** blue-green and fading means Bionic is up, a spinning loop means a model is working right now, red-pink means it's down
- one click shows loaded models, tokens and memory, without opening Bionic
- a pulse check restarts Bionic and reloads your pinned models if something drops, so your other apps keep working close to 24/7

## Before you start: you need Bionic

Mini Bionic is a companion to **[Bionic by LM Studio](https://lmstudio.ai/bionic)**. It doesn't run models itself and doesn't replace Bionic.

1. Install **Bionic** from [lmstudio.ai/bionic](https://lmstudio.ai/bionic).
2. In Bionic, download your models and choose their settings: context length, engine, GPU offload, and which ones load. All of that stays in Bionic.
3. In Bionic, turn on its local server if your other apps connect to it.
4. Then install Mini Bionic. It watches Bionic, shows what it's doing, and keeps it running.

Mini Bionic uses Bionic's `lms` command (installed with Bionic at `~/.lmstudio/bin/lms`) for model lists and loading. See the [LM Studio docs](https://lmstudio.ai/docs) and the [`lms` CLI docs](https://lmstudio.ai/docs/cli).

## What it does

- **Menu bar icon:** fades light blue to light green while Bionic runs, and slowly red to pink when it's closed or not answering. A spinning loop appears beside it while a model is generating.
- **Loaded models:** status, context length and size for each, with Reload and Eject. A model that is working shows a spinning loop.
- **My models:** the models on disk. Load one, or pin it so the pulse check reloads it if it drops.
- **Tokens today:** tokens written, last reply, speed and last prompt, read from Bionic's server logs.
- **Memory:** live memory used by Bionic and its models, by the whole Mac, and by Mini Bionic itself.
- **Pulse check** (every N minutes, default 5):
  - starts Bionic if it's closed
  - restarts it after 2 failed checks in a row, at most once every 3 minutes
  - reloads pinned models
  - logs every restart to `~/Library/Logs/MiniBionic.log`
- **Updates:** when a newer release is published here, an "Update available" bar appears at the bottom of the panel. **Update now** shows each step (download, signature check, install, reopen) in a progress window. It downloads the update, checks that it is signed by demelos LLC and notarized by Apple, replaces the app and reopens it.

## Screenshots

| Panel | Update available |
|---|---|
| ![Panel](docs/screenshots/panel.png) | ![Update available](docs/screenshots/panel-update.png) |

| Welcome | Updating |
|---|---|
| ![Welcome window](docs/screenshots/welcome.png) | ![Update in progress](docs/screenshots/updating.png) |

Menu bar icon (light and dark menu bars):

![Menu bar icon states](docs/screenshots/menubar-icons.png)

## Install

**From Terminal** (one line, installs or updates to the latest version):

```bash
curl -fsSL https://raw.githubusercontent.com/fabiodemelo/MiniBionic/main/install.sh | bash
```

It downloads the latest disk image from this repo's releases, checks that the app is signed by demelos LLC and notarized by Apple, copies it into Applications and opens it. Read [install.sh](install.sh) first if you like; it's short.

**By hand:**

1. [Download MiniBionic.dmg](https://github.com/fabiodemelo/MiniBionic/releases/latest/download/MiniBionic.dmg) (always the latest version; older ones are on the [Releases](https://github.com/fabiodemelo/MiniBionic/releases) page).
2. Open it and drag **Mini Bionic** into **Applications**.
3. Open it. A welcome window checks that Bionic is running and finds your models, then the icon waits in the menu bar.
4. Optional: in the panel, tick **Open Mini Bionic at login**.

Requires macOS 14 or later and [Bionic](https://lmstudio.ai/bionic) installed (see [Before you start](#before-you-start-you-need-bionic)).

## FAQ

**Do I have to keep the Bionic app open?**
Bionic has to be *running*, but its window doesn't need to be open. Bionic is the engine: it loads the models and runs the local server your other apps talk to, so if Bionic quits, those apps lose their models. Its window can stay closed; Bionic keeps running in the background with its own menu bar icon. Mini Bionic doesn't need the window either, and if Bionic quits, the pulse check starts it again, hidden, without popping its window in front of you.

**Does Mini Bionic send anything anywhere?**
No. It reads Bionic's status on your Mac. The only network call is a check of this repository's latest release, every 6 hours, for the update bar.

**Where do I change models, context length or other model settings?**
In Bionic. Mini Bionic shows the models and can load, reload or eject them, but every model setting is Bionic's. **Open Bionic** in the panel takes you there.

**How do updates work?**
When a new version is published here, an "Update available" bar appears at the bottom of the panel. **Update now** downloads it, checks that it is signed by demelos LLC and notarized by Apple, replaces the app and reopens it. A download that fails either check is not installed.

## Build from source

```bash
./build.sh
```

Runs the tests, builds a release, installs `~/Applications/Mini Bionic.app` and opens it. To render the panel and icons as PNGs, run `MiniBionic --snapshot <folder>`.

`./release.sh` builds the signed, notarized disk image. It needs a Developer ID certificate and an App Store Connect API key; see the top of the script.

## Credits

Built by [Fabio DeMelo](https://github.com/fabiodemelo) at [demelos LLC](https://www.demelos.com).


Mini Bionic is an independent companion app. It is not made by, affiliated with or endorsed by Element Labs.

- **[Bionic](https://lmstudio.ai/bionic) / [LM Studio](https://lmstudio.ai)** by Element Labs, Inc. runs the models. Mini Bionic only watches and controls it.
- **[lms](https://github.com/lmstudio-ai/lms)**, LM Studio's command line tool (MIT license), supplies the model lists and does the loading and unloading.
- The menu bar icon redraws the shape of Bionic's tray icon in code, so you can tell the two apps belong together. No Element Labs image files are included.

LM Studio and Bionic are trademarks of their owners.

## License

[MIT](LICENSE). © 2026 demelos LLC.

Powered by [demelos LLC](https://www.demelos.com).
