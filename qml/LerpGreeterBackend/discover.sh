#!/bin/sh
etc=$1
cache=$2
state=$3
wl=$4
xs=$5

read_or_empty() { [ -r "$1" ] && cat "$1" 2>/dev/null || true; }

host=$(cat /etc/hostname 2>/dev/null || uname -n 2>/dev/null || true)
wifi=-1
eth=0
if command -v nmcli >/dev/null 2>&1; then
    sig=$(nmcli -t -f ACTIVE,SIGNAL dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}')
    [ -n "$sig" ] && wifi=$sig
    nmcli -t -f TYPE,STATE dev 2>/dev/null | grep -q "^ethernet:connected$" && eth=1
fi

kb=""
kblayouts=""
kbvariants=""
caps="0"
if command -v hyprctl >/dev/null 2>&1; then
    devs=$(hyprctl devices -j 2>/dev/null || true)
    if [ -n "$devs" ]; then
        kb=$(printf '%s' "$devs" | jq -r '[.keyboards[]? | select(.main==true) | .active_keymap][0] // [.keyboards[]?.active_keymap][0] // ""' 2>/dev/null || true)
        kblayouts=$(printf '%s' "$devs" | jq -r '[.keyboards[]? | select(.main==true) | .layout][0] // [.keyboards[]?.layout][0] // ""' 2>/dev/null || true)
        kbvariants=$(printf '%s' "$devs" | jq -r '[.keyboards[]? | select(.main==true) | .variant][0] // [.keyboards[]?.variant][0] // ""' 2>/dev/null || true)
        caps=$(printf '%s' "$devs" | jq -r 'if ([.keyboards[]? | select(.main==true) | .capsLock][0] // false) then "1" else "0" end' 2>/dev/null || printf '0')
    fi
fi
if [ -z "$kblayouts" ] && [ -r /etc/X11/xorg.conf.d/00-keyboard.conf ]; then
    kblayouts=$(awk '/Option[[:space:]]+"XkbLayout"/{gsub(/"/,"",$3); print $3; exit}' /etc/X11/xorg.conf.d/00-keyboard.conf 2>/dev/null || true)
    kbvariants=$(awk '/Option[[:space:]]+"XkbVariant"/{gsub(/"/,"",$3); print $3; exit}' /etc/X11/xorg.conf.d/00-keyboard.conf 2>/dev/null || true)
fi
if [ -z "$kblayouts" ] && [ -r /etc/vconsole.conf ]; then
    kblayouts=$(awk -F= '/^XKBLAYOUT=/{gsub(/"/,"",$2); print $2; exit}' /etc/vconsole.conf 2>/dev/null || true)
    kbvariants=$(awk -F= '/^XKBVARIANT=/{gsub(/"/,"",$2); print $2; exit}' /etc/vconsole.conf 2>/dev/null || true)
fi
if [ "$caps" != "1" ]; then
    grep -q '^1$' /sys/class/leds/*capslock/brightness 2>/dev/null && caps="1" || true
fi

has_startx=0
command -v startx >/dev/null 2>&1 && has_startx=1
has_orca=0
command -v orca >/dev/null 2>&1 && has_orca=1

exec_ok() {
    f=$1
    te=$(awk -F= '/^TryExec=/{print substr($0, 9); exit}' "$f" 2>/dev/null || true)
    if [ -n "$te" ]; then
        case "$te" in /*) [ -x "$te" ] ;; *) command -v "$te" >/dev/null 2>&1 ;; esac
        return $?
    fi
    ex=$(awk -F= '/^Exec=/{print substr($0, 6); exit}' "$f" 2>/dev/null | awk '{gsub(/^["\047]|["\047]$/, "", $1); print $1}')
    [ -n "$ex" ] || return 1
    case "$ex" in /*) [ -x "$ex" ] ;; *) command -v "$ex" >/dev/null 2>&1 ;; esac
}

accounts=$(
    for f in /var/lib/AccountsService/users/*; do
        [ -r "$f" ] || continue
        u=$(basename "$f")
        xsess=$(awk -F= '/^(Session|XSession)=/{print $2; exit}' "$f" 2>/dev/null || true)
        [ -n "$xsess" ] && jq -n --arg u "$u" --arg s "$xsess" '{user:$u,session:$s}'
    done | jq -s .
)

profiles=$(
    for d in "$cache"/users/*; do
        [ -d "$d" ] || continue
        u=$(basename "$d")
        p=$(read_or_empty "$d/profile.json")
        wp=""
        for f in "$d"/wallpaper "$d"/wallpaper.*; do
            [ -r "$f" ] && { wp=$f; break; }
        done
        av=""
        for f in "$d"/avatar "$d"/avatar.* "/var/lib/AccountsService/icons/$u"; do
            [ -r "$f" ] && { av=$f; break; }
        done
        jq -n --arg u "$u" --arg p "$p" --arg wp "$wp" --arg av "$av" '{user:$u,profile:$p,wallpaper:$wp,avatar:$av}'
    done | jq -s .
)

sessions=$(
    for pair in "wayland:$wl" "wayland:/usr/local/share/wayland-sessions" "x11:$xs" "x11:/usr/local/share/xsessions"; do
        t=${pair%%:*}
        dir=${pair#*:}
        [ -d "$dir" ] || continue
        if [ "$t" = "x11" ] && [ "$has_startx" -eq 0 ]; then
            continue
        fi
        for f in "$dir"/*.desktop; do
            [ -r "$f" ] || continue
            exec_ok "$f" || continue
            jq -n --arg path "$f" --arg type "$t" --arg text "$(cat "$f" 2>/dev/null || true)" '{path:$path,type:$type,text:$text}'
        done
    done | jq -s .
)

jq -n \
    --arg hostname "$host" \
    --arg wifi "$wifi" \
    --arg eth "$eth" \
    --arg kb "$kb" \
    --arg kblayouts "$kblayouts" \
    --arg kbvariants "$kbvariants" \
    --arg caps "$caps" \
    --arg hasStartx "$has_startx" \
    --arg hasOrca "$has_orca" \
    --arg config "$(read_or_empty "$etc/config.json")" \
    --arg state "$(read_or_empty "$state/state.json")" \
    --arg passwd "$(read_or_empty /etc/passwd)" \
    --argjson accounts "$accounts" \
    --argjson profiles "$profiles" \
    --argjson sessions "$sessions" \
    '{hostname:$hostname,wifi:$wifi,eth:$eth,kb:$kb,kblayouts:$kblayouts,kbvariants:$kbvariants,caps:$caps,hasStartx:$hasStartx,hasOrca:$hasOrca,config:$config,state:$state,passwd:$passwd,accounts:$accounts,profiles:$profiles,sessions:$sessions}'
