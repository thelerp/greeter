#!/bin/sh
# Offline tests for greeter compositor config, sync helper, and system installer.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)

fail() {
    echo "install-test: FAIL: $1" >&2
    exit 1
}

if command -v luac >/dev/null 2>&1; then
    luac -p "$ROOT/config/hyprland.lua" || fail "luac rejected config/hyprland.lua"
fi
sh -n "$ROOT/bin/lerp-greeter-session" || fail "sh -n failed on lerp-greeter-session"
sh -n "$ROOT/bin/lerp-greeter-run" || fail "sh -n failed on lerp-greeter-run"
sh -n "$ROOT/bin/lerp-greeter-sync" || fail "sh -n failed on lerp-greeter-sync"
sh -n "$ROOT/qml/LerpGreeterBackend/discover.sh" || fail "sh -n failed on discover.sh"
bash -n "$ROOT/scripts/install.sh" || fail "bash -n failed on scripts/install.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/lerp-greeter-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

HOME="$TMP/userdir"
XDG_CONFIG_HOME="$TMP/userdir/.config"
XDG_DATA_HOME="$TMP/userdir/.local/share"
export HOME XDG_CONFIG_HOME XDG_DATA_HOME
mkdir -p "$XDG_CONFIG_HOME/lerp" "$XDG_CONFIG_HOME/hypr/conf.d" "$XDG_DATA_HOME/lerp/hyprlerp/bin" "$TMP/cache" "$TMP/etc"
printf '#!/bin/sh\nexit 0\n' >"$XDG_DATA_HOME/lerp/hyprlerp/bin/Hyprland"
chmod 755 "$XDG_DATA_HOME/lerp/hyprlerp/bin/Hyprland"

printf 'fake-png' >"$TMP/userdir/wall.png"
printf 'fake-avatar' >"$TMP/userdir/.face"
cat >"$XDG_CONFIG_HOME/lerp/config.json" <<EOF
{
  "appearance": { "variant": "lerp" },
  "bar": {
    "wallpaperPath": "$TMP/userdir/wall.png",
    "darkMode": false,
    "use24h": false,
    "uiLanguage": "en",
    "clock": { "size": 140, "material": "glass" }
  }
}
EOF
printf 'hl.monitor({ output = "DP-1", mode = "preferred", position = "0x0", scale = 2 })\n' >"$XDG_CONFIG_HOME/hypr/conf.d/00-monitors.lua"
printf 'hl.config({ input = { kb_layout = "us,ara" } })\n' >"$XDG_CONFIG_HOME/hypr/conf.d/60-input.lua"

LERP_GREETER_USER=testuser "$ROOT/bin/lerp-greeter-sync" --dry-run --system \
    --cache-dir "$TMP/cache" --etc-dir "$TMP/etc" --compositor-dest "$TMP/compositor/bin/Hyprland" >/dev/null
[ ! -e "$TMP/cache/users/testuser/profile.json" ] || fail "dry-run wrote profile.json"
[ ! -e "$TMP/compositor/bin/Hyprland" ] || fail "dry-run wrote compositor binary"

LERP_GREETER_USER=testuser "$ROOT/bin/lerp-greeter-sync" --system \
    --cache-dir "$TMP/cache" --etc-dir "$TMP/etc" --compositor-dest "$TMP/compositor/bin/Hyprland" >/dev/null

PROFILE="$TMP/cache/users/testuser/profile.json"
[ -f "$PROFILE" ] || fail "sync did not write profile.json"
[ -f "$TMP/cache/users/testuser/wallpaper.png" ] || fail "sync did not copy wallpaper"
[ -f "$TMP/cache/users/testuser/avatar" ] || fail "sync did not copy avatar"
[ -f "$TMP/etc/monitors.lua" ] || fail "sync --system did not copy monitors.lua"
[ -f "$TMP/etc/input.lua" ] || fail "sync --system did not copy input.lua"
[ -x "$TMP/compositor/bin/Hyprland" ] || fail "sync --system did not mirror hyprlerp binary"
jq -e '.variant == "lerp" and .darkMode == false and .use24h == false and .clockCfg.size == 140' "$PROFILE" >/dev/null \
    || fail "profile.json contents unexpected"

for bad_user in "." ".." "../evil" "bad/user" "bad user"; do
    if LERP_GREETER_USER="$bad_user" "$ROOT/bin/lerp-greeter-sync" --dry-run \
        --cache-dir "$TMP/cache" --etc-dir "$TMP/etc" >/dev/null 2>&1; then
        fail "sync accepted invalid username: $bad_user"
    fi
done

if command -v luac >/dev/null 2>&1; then
    printf 'this is not valid lua ((( \n' >"$XDG_CONFIG_HOME/hypr/conf.d/00-monitors.lua"
    if LERP_GREETER_USER=testuser "$ROOT/bin/lerp-greeter-sync" --system \
        --cache-dir "$TMP/cache" --etc-dir "$TMP/etc" --compositor-dest "$TMP/compositor/bin/Hyprland" >/dev/null 2>&1; then
        fail "sync --system deployed invalid Lua file"
    fi
fi

cat >"$XDG_CONFIG_HOME/lerp/config.json" <<EOF
{
  "appearance": { "variant": "lerp" },
  "bar": {
    "darkMode": false,
    "use24h": false,
    "uiLanguage": "auto",
    "clock": { "size": 120 }
  }
}
EOF
LERP_GREETER_USER=emptywall "$ROOT/bin/lerp-greeter-sync" \
    --cache-dir "$TMP/cache" --etc-dir "$TMP/etc" >/dev/null
jq -e '.wallpaper == "" and .variant == "lerp" and .darkMode == false and .use24h == false and .uiLanguage == "" and .clockCfg.size == 120' \
    "$TMP/cache/users/emptywall/profile.json" >/dev/null \
    || fail "profile.json with empty wallpaperPath unexpected"

STAGE="$TMP/stage"
mkdir -p "$STAGE/etc/greetd" "$STAGE/etc/pam.d"
printf '[terminal]\nvt = 1\n# original\n' >"$STAGE/etc/greetd/config.toml"
cat >"$STAGE/etc/pam.d/greetd" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
EOF

for bad_user in "." ".." "../evil" 'bad"user' "bad user"; do
    if bash "$ROOT/scripts/install.sh" --dry-run --root "$STAGE" --seamless "$bad_user" >/dev/null 2>&1; then
        fail "install accepted invalid --seamless username: $bad_user"
    fi
done

bash "$ROOT/scripts/install.sh" --dry-run --root "$STAGE" >/dev/null
[ ! -e "$STAGE/usr/share/lerp-greeter/ui/shell.qml" ] || fail "install --dry-run wrote files"

bash "$ROOT/scripts/install.sh" --root "$STAGE" --seamless testuser >/dev/null
[ -f "$STAGE/usr/share/lerp-greeter/qml/LerpGreeterBackend/qmldir" ] || fail "missing staged LerpGreeterBackend/qmldir"
[ -f "$STAGE/usr/share/lerp-greeter/qml/LerpGreeterBackend/GreeterBackend.qml" ] || fail "missing staged GreeterBackend.qml"
[ -f "$STAGE/usr/share/lerp-greeter/qml/LerpGreeterBackend/discover.sh" ] || fail "missing staged discover.sh"
[ -f "$STAGE/usr/share/lerp-greeter/ui/shell.qml" ] || fail "missing staged ui/shell.qml"
[ -f "$STAGE/usr/share/lerp-greeter/qml/LerpSurfaceKit/qmldir" ] || fail "missing staged qml/LerpSurfaceKit/qmldir"
[ -f "$STAGE/usr/share/lerp-greeter/hyprland.lua" ] || fail "missing staged hyprland.lua"
[ -x "$STAGE/usr/local/bin/lerp-greeter-session" ] || fail "missing staged lerp-greeter-session"
[ -x "$STAGE/usr/local/bin/lerp-greeter-run" ] || fail "missing staged lerp-greeter-run"
[ -x "$STAGE/usr/local/bin/lerp-greeter-sync" ] || fail "missing staged lerp-greeter-sync"
grep -q '^vt = next$' "$STAGE/etc/greetd/config.toml" || fail "missing vt = next in greetd config"
grep -q '\[initial_session\]' "$STAGE/etc/greetd/config.toml" || fail "missing [initial_session]"
grep -q 'user = "testuser"' "$STAGE/etc/greetd/config.toml" || fail "missing seamless user"
grep -Eq '^-auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so$' "$STAGE/etc/pam.d/greetd" || fail "missing pam_gnome_keyring auth line"
grep -Eq '^-session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so[[:space:]]+auto_start$' "$STAGE/etc/pam.d/greetd" || fail "missing pam_gnome_keyring session line"

# Pre-existing lerp.desktop must prevent installing a duplicate lerp-session.desktop.
STAGE_DUP="$TMP/stage-dup"
mkdir -p "$STAGE_DUP/usr/share/wayland-sessions"
printf '[Desktop Entry]\nName=Lerp\nExec=/usr/local/bin/hyprlerp-session\n' >"$STAGE_DUP/usr/share/wayland-sessions/lerp.desktop"
bash "$ROOT/scripts/install.sh" --root "$STAGE_DUP" >/dev/null
[ ! -e "$STAGE_DUP/usr/share/wayland-sessions/lerp-session.desktop" ] || fail "install created duplicate lerp-session.desktop alongside lerp.desktop"

# Re-running install must not duplicate pam_gnome_keyring lines.
bash "$ROOT/scripts/install.sh" --root "$STAGE" --seamless testuser >/dev/null
[ "$(grep -c 'pam_gnome_keyring\.so' "$STAGE/etc/pam.d/greetd")" -eq 2 ] || fail "pam_gnome_keyring lines duplicated on reinstall"

# Debian/Ubuntu @include PAM layout works too.
STAGE_DEB="$TMP/stage-deb"
mkdir -p "$STAGE_DEB/etc/pam.d"
cat >"$STAGE_DEB/etc/pam.d/greetd" <<'EOF'
#%PAM-1.0
@include common-auth
@include common-account
@include common-session
EOF
bash "$ROOT/scripts/install.sh" --root "$STAGE_DEB" >/dev/null
grep -Eq '^-auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so$' "$STAGE_DEB/etc/pam.d/greetd" || fail "missing pam_gnome_keyring auth on debian PAM"
grep -Eq '^-session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so[[:space:]]+auto_start$' "$STAGE_DEB/etc/pam.d/greetd" || fail "missing pam_gnome_keyring session on debian PAM"

bash "$ROOT/scripts/install.sh" --uninstall --root "$STAGE" >/dev/null
[ ! -e "$STAGE/usr/share/lerp-greeter" ] || fail "uninstall left /usr/share/lerp-greeter"
[ ! -e "$STAGE/usr/local/bin/lerp-greeter-session" ] || fail "uninstall left lerp-greeter-session"
grep -q '# original' "$STAGE/etc/greetd/config.toml" || fail "uninstall did not restore greetd config backup"
! grep -q 'pam_gnome_keyring\.so' "$STAGE/etc/pam.d/greetd" || fail "uninstall did not restore greetd PAM backup"

# Verify discover.sh produces valid JSON and handles quoted Exec + TryExec filtering.
DISC="$TMP/discover"
mkdir -p "$DISC/etc" "$DISC/cache/users/alice" "$DISC/state" "$DISC/wl" "$DISC/xs" "$DISC/bin dir"
printf '{"variant":"lerp"}\n' >"$DISC/etc/config.json"
printf '{"lastUser":"alice"}\n' >"$DISC/state/state.json"
printf '{"darkMode":false}\n' >"$DISC/cache/users/alice/profile.json"
printf 'wp' >"$DISC/cache/users/alice/wallpaper.png"
printf '#!/bin/sh\nexit 0\n' >"$DISC/bin dir/my compositor"
chmod 755 "$DISC/bin dir/my compositor"
cat >"$DISC/wl/quoted.desktop" <<EOF
[Desktop Entry]
Name=Quoted
Exec="$DISC/bin dir/my compositor" --flag
Type=Application
EOF
cat >"$DISC/wl/missing.desktop" <<'EOF'
[Desktop Entry]
Name=Missing
TryExec=/nonexistent-binary-for-lerp-test
Exec=/bin/true
Type=Application
EOF
disc_json=$(sh "$ROOT/qml/LerpGreeterBackend/discover.sh" \
    "$DISC/etc" "$DISC/cache" "$DISC/state" "$DISC/wl" "$DISC/xs")
printf '%s' "$disc_json" | jq -e '
    (.config | fromjson | .variant == "lerp")
    and (.state | fromjson | .lastUser == "alice")
    and (.profiles | any(.user == "alice" and (.wallpaper | endswith("/wallpaper.png"))))
    and (.sessions | any(.path | endswith("/quoted.desktop")))
    and (.sessions | all(.path | endswith("/missing.desktop") | not))
' >/dev/null || fail "discover.sh JSON output unexpected"

echo "install-test: ok"
