#!/usr/bin/env bash
# System installer for Lerp's greetd Wayland greeter (`greeter`).
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
GREETER_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
LERP_DIR="${LERP_DIR:-$(cd -- "$GREETER_ROOT/.." && pwd)/lerp}"
MAC_DIR="${LERP_MAC_DIR:-$(cd -- "$GREETER_ROOT/.." && pwd)/mac}"

DRY_RUN=0
UNINSTALL=0
NO_ENABLE=0
SEAMLESS_USER=""
ROOT_PREFIX=""
THEME_DIR=""

usage() {
    cat <<'EOF'
usage: scripts/install.sh [options]

  --dry-run            print actions without modifying the filesystem
  --theme DIR          greeter UI theme directory containing shell.qml
                       (default: ../mac/config/quickshell/LerpGreeter, or built-in fallback)
  --seamless [USER]    configure greetd [initial_session] for single-user LUKS auto-login
                       (logging out still drops cleanly into the greeter)
  --no-enable          install files and greetd config without enabling greetd.service
  --uninstall          remove greeter files and restore latest /etc/greetd/config.toml backup
  --root DIR           stage installation under DIR (for testing/packaging; implies --no-enable)
EOF
}

while (($#)); do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --uninstall) UNINSTALL=1 ;;
        --no-enable) NO_ENABLE=1 ;;
        --theme)
            shift
            THEME_DIR="${1:?missing --theme directory}"
            ;;
        --seamless)
            if (($# >= 2)) && [[ "$2" != --* ]]; then
                SEAMLESS_USER="$2"
                shift
                if [[ -z "$SEAMLESS_USER" ]]; then
                    echo "install: invalid --seamless username" >&2
                    exit 2
                fi
            else
                SEAMLESS_USER="${SUDO_USER:-${USER:-$(id -un)}}"
            fi
            ;;
        --root)
            shift
            ROOT_PREFIX="${1:?missing --root directory}"
            NO_ENABLE=1
            ;;
        -h|--help) usage; exit 0 ;;
        *) echo "install: unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

if [[ -n "$SEAMLESS_USER" ]]; then
    if [[ "$SEAMLESS_USER" == "." || "$SEAMLESS_USER" == ".." || ! "$SEAMLESS_USER" =~ ^[a-zA-Z0-9._-]+$ ]]; then
        echo "install: invalid --seamless username: $SEAMLESS_USER" >&2
        exit 2
    fi
fi

run_priv() {
    if ((DRY_RUN)); then
        printf '[dry-run]'
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi
    if [[ -n "$ROOT_PREFIX" || "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

TARGET_SHARE="${ROOT_PREFIX}/usr/share/lerp-greeter"
TARGET_BIN="${ROOT_PREFIX}/usr/local/bin"
TARGET_ETC="${ROOT_PREFIX}/etc/lerp-greeter"
TARGET_STATE="${ROOT_PREFIX}/var/lib/lerp-greeter"
TARGET_CACHE="${ROOT_PREFIX}/var/cache/lerp-greeter"
TARGET_GREETD_DIR="${ROOT_PREFIX}/etc/greetd"
TARGET_GREETD_CFG="${TARGET_GREETD_DIR}/config.toml"
TARGET_SESSIONS="${ROOT_PREFIX}/usr/share/wayland-sessions"

if ((UNINSTALL)); then
    echo "Removing greeter from ${ROOT_PREFIX:-/}..."
    run_priv rm -rf "$TARGET_SHARE"
    run_priv rm -f "$TARGET_BIN/lerp-greeter-session" "$TARGET_BIN/lerp-greeter-run" "$TARGET_BIN/lerp-greeter-sync"
    latest_bak=""
    for bak in "$TARGET_GREETD_CFG".lerp-backup.*; do
        [[ -f "$bak" ]] && latest_bak="$bak"
    done
    if [[ -n "$latest_bak" ]]; then
        echo "Restoring greetd config from $latest_bak"
        run_priv cp -a "$latest_bak" "$TARGET_GREETD_CFG"
    fi
    echo "Greeter removed. State and cache under $TARGET_STATE and $TARGET_CACHE were preserved."
    exit 0
fi

BACKEND_QML_SRC="$GREETER_ROOT/qml"
HYPR_SRC="$GREETER_ROOT/config/hyprland.lua"
SESSION_BIN_SRC="$GREETER_ROOT/bin/lerp-greeter-session"
RUN_BIN_SRC="$GREETER_ROOT/bin/lerp-greeter-run"
SYNC_BIN_SRC="$GREETER_ROOT/bin/lerp-greeter-sync"
DESKTOP_SRC="$LERP_DIR/applications/lerp-session.desktop"

if [[ -z "$THEME_DIR" ]]; then
    if [[ -r "$MAC_DIR/config/quickshell/LerpGreeter/shell.qml" ]]; then
        THEME_DIR="$MAC_DIR/config/quickshell/LerpGreeter"
    else
        THEME_DIR="$GREETER_ROOT/qml/fallback"
    fi
fi

for req in "$BACKEND_QML_SRC/LerpGreeterBackend/qmldir" "$BACKEND_QML_SRC/LerpGreeterBackend/GreeterBackend.qml" "$BACKEND_QML_SRC/LerpGreeterBackend/discover.sh" "$THEME_DIR/shell.qml" "$HYPR_SRC" "$SESSION_BIN_SRC" "$RUN_BIN_SRC" "$SYNC_BIN_SRC"; do
    [[ -r "$req" ]] || { echo "install: missing required source file: $req" >&2; exit 1; }
done

if [[ -z "$ROOT_PREFIX" ]]; then
    PATH="/opt/lerp/current/bin:/usr/local/sbin:/usr/sbin:/sbin:$PATH"
    missing=()
    for cmd in greetd qs Hyprland jq; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done
    if ((${#missing[@]} > 0)); then
        echo "install: missing required commands: ${missing[*]}" >&2
        echo "Install greetd, jq, and the Lerp runtime (qs + Hyprland) first." >&2
        if ((!DRY_RUN)); then
            exit 1
        fi
    fi
fi

GREETER_USER="greeter"
if [[ -z "$ROOT_PREFIX" ]]; then
    for cand in greeter _greetd greetd; do
        if id -u "$cand" >/dev/null 2>&1; then
            GREETER_USER="$cand"
            break
        fi
    done
fi

run_priv install -d -m 0755 "$TARGET_SHARE" "$TARGET_BIN" "$TARGET_ETC" "$TARGET_SESSIONS"
run_priv rm -rf "$TARGET_SHARE"
run_priv install -d -m 0755 "$TARGET_SHARE/qml" "$TARGET_SHARE/ui"
run_priv cp -a "$BACKEND_QML_SRC/." "$TARGET_SHARE/qml/"
run_priv cp -a "$THEME_DIR/." "$TARGET_SHARE/ui/"
SURFACE_KIT_DIR="$(dirname -- "$THEME_DIR")/LerpSurfaceKit"
if [[ -d "$SURFACE_KIT_DIR" ]]; then
    run_priv install -d -m 0755 "$TARGET_SHARE/LerpSurfaceKit"
    run_priv cp -a "$SURFACE_KIT_DIR/." "$TARGET_SHARE/LerpSurfaceKit/"
fi
run_priv install -m 0644 "$HYPR_SRC" "$TARGET_SHARE/hyprland.lua"
run_priv install -m 0755 "$SESSION_BIN_SRC" "$TARGET_BIN/lerp-greeter-session"
run_priv install -m 0755 "$RUN_BIN_SRC" "$TARGET_BIN/lerp-greeter-run"
run_priv install -m 0755 "$SYNC_BIN_SRC" "$TARGET_BIN/lerp-greeter-sync"

if [[ -r "$DESKTOP_SRC" && ! -f "$TARGET_SESSIONS/lerp-session.desktop" ]]; then
    run_priv install -m 0644 "$DESKTOP_SRC" "$TARGET_SESSIONS/lerp-session.desktop"
fi

run_priv install -d -m 0750 "$TARGET_STATE"
run_priv install -d -m 0755 "$TARGET_CACHE" "$TARGET_CACHE/users"
if [[ -z "$ROOT_PREFIX" ]] && id -u "$GREETER_USER" >/dev/null 2>&1; then
    greeter_group=$(id -gn "$GREETER_USER")
    run_priv chown "${GREETER_USER}:${greeter_group}" "$TARGET_STATE"
fi

tmp_cfg=$(mktemp "${TMPDIR:-/tmp}/lerp-greetd.XXXXXX")
trap 'rm -f "$tmp_cfg"' EXIT HUP INT TERM

{
    cat <<'EOF'
# Managed by Lerp greeter (scripts/install.sh).
[terminal]
vt = 1

EOF
    if [[ -n "$SEAMLESS_USER" ]]; then
        seamless_cmd="Hyprland"
        if [[ -x "${ROOT_PREFIX}/usr/local/bin/hyprlerp-session" || -x "/usr/local/bin/hyprlerp-session" ]]; then
            seamless_cmd="/usr/local/bin/hyprlerp-session"
        elif [[ -x "${ROOT_PREFIX}/usr/bin/start-hyprland" || -x "/usr/bin/start-hyprland" ]]; then
            seamless_cmd="start-hyprland"
        fi
        cat <<EOF
[initial_session]
command = "$seamless_cmd"
user = "$SEAMLESS_USER"

EOF
    fi
    cat <<EOF
[default_session]
command = "/usr/local/bin/lerp-greeter-session"
user = "$GREETER_USER"
EOF
} >"$tmp_cfg"

run_priv install -d -m 0755 "$TARGET_GREETD_DIR"
if [[ -f "$TARGET_GREETD_CFG" ]]; then
    stamp=$(date +%Y%m%d-%H%M%S)
    run_priv cp -a "$TARGET_GREETD_CFG" "$TARGET_GREETD_CFG.lerp-backup.$stamp"
fi
run_priv install -m 0644 "$tmp_cfg" "$TARGET_GREETD_CFG"

if ((!NO_ENABLE)) && [[ -z "$ROOT_PREFIX" ]] && command -v systemctl >/dev/null 2>&1; then
    conflicts=()
    for dm in sddm gdm lightdm ly lxdm; do
        if systemctl is-enabled --quiet "${dm}.service" 2>/dev/null; then
            conflicts+=("${dm}.service")
        fi
    done
    if ((${#conflicts[@]} > 0)); then
        echo "Warning: conflicting display manager(s) enabled: ${conflicts[*]}" >&2
        echo "Disable them first, e.g.:" >&2
        echo "  sudo systemctl disable ${conflicts[*]} && sudo systemctl enable greetd.service" >&2
    else
        run_priv systemctl enable greetd.service
        if [[ "$(systemctl get-default 2>/dev/null || true)" == "multi-user.target" ]]; then
            run_priv systemctl set-default graphical.target
        fi
    fi
fi

echo "Greeter install complete."
echo "Optional: run 'lerp-greeter-sync' (or 'lerp-greeter-sync --system') to mirror wallpaper, avatar, and monitor/input settings."
