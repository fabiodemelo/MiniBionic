# Mini Bionic

A small macOS menu bar app that keeps [Bionic](https://lmstudio.ai) (LM Studio) running and shows its local models at a glance.

![Mini Bionic panel](panel-preview.png)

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

## Install

1. Download the latest `MiniBionic-<version>.dmg` from [Releases](https://github.com/fabiodemelo/MiniBionic/releases/latest).
2. Open it and drag **Mini Bionic** into **Applications**.
3. Open it. A welcome window checks that Bionic is running and finds your models, then the icon waits in the menu bar.

![Welcome window](welcome-preview.png)

Requires macOS 14 or later and Bionic (LM Studio) with its `lms` command at `~/.lmstudio/bin/lms`.

## Build from source

```bash
./build.sh
```

Runs the tests, builds a release, installs `~/Applications/Mini Bionic.app` and opens it. To render the panel and icons as PNGs, run `MiniBionic --snapshot <folder>`.

`./release.sh` builds the signed, notarized disk image. It needs a Developer ID certificate and an App Store Connect API key; see the top of the script.

## Credits

Mini Bionic is an independent companion app. It is not made by, affiliated with or endorsed by Element Labs.

- **Bionic / LM Studio** by [Element Labs, Inc.](https://lmstudio.ai) runs the models. Mini Bionic only watches and controls it.
- **[lms](https://github.com/lmstudio-ai/lms)**, LM Studio's command line tool (MIT license), supplies the model lists and does the loading and unloading.
- The menu bar icon redraws the shape of Bionic's tray icon in code, so you can tell the two apps belong together. No Element Labs image files are included.

LM Studio and Bionic are trademarks of their owners.

## License

[MIT](LICENSE). © 2026 demelos LLC.

Powered by [demelos LLC](https://www.demelos.com).
