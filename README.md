# greeter

Presentation-agnostic **`greetd`** Wayland greeter backend for [Lerp](https://github.com/thelerp), paired with swappable visual frontends (such as the macOS-inspired look in [`mac/config/quickshell/LerpGreeter`](https://github.com/thelerp/mac)).

| Path | Contents |
| --- | --- |
| `qml/LerpGreeterBackend/` | Shared `LerpGreeterBackend` QML module (`GreeterBackend.qml`, `GreeterState.js`, `SessionDiscovery.js`, `UserDiscovery.js`, `GreeterSettings.js`) |
| `qml/fallback/` | Minimal boot-safe fallback UI when no visual frontend theme is installed |
| `config/hyprland.lua` | Locked-down Hyprland Lua config run under the unprivileged `greeter` user |
| `bin/` | `lerp-greeter-session` (`greetd` entrypoint), `lerp-greeter-run` (crash fallback runner), `lerp-greeter-sync` (opt-in user appearance sync) |
| `scripts/install.sh` | System installer (`--theme DIR`, `--seamless`, `--dry-run`, `--uninstall`) |
| `tests/` | Offline backend logic, hardening/lint, sync, and staging installer test suite (`tests/run.sh`) |

## Preview (without touching `/etc/greetd`)

Preview with the macOS look from `../mac`:

```sh
QML_IMPORT_PATH=$PWD/qml LERP_GREETER_DEBUG=1 LERP_GREETER_PREVIEW=1 \
  qs -p ../mac/config/quickshell/LerpGreeter
```

## Install

Requires `greetd`, `quickshell` (`>= 0.3.2`), `hyprland`, and `jq`. Automatically picks up `../mac/config/quickshell/LerpGreeter` as the default visual theme (override with `--theme DIR`):

```sh
./scripts/install.sh --dry-run
./scripts/install.sh
```

For single-user LUKS-encrypted machines, pass `--seamless` (or `--seamless <user>`). Sync your wallpaper, avatar, dark mode, and monitor/keyboard overrides opt-in with `lerp-greeter-sync --system`.

## Test

```sh
sh tests/run.sh
```

## License

GNU General Public License v3.0 or later (`GPL-3.0-or-later`); see [`LICENSE`](LICENSE).
