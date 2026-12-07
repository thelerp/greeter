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
if command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    devs=$(hyprctl devices -j 2>/dev/null || true)
    if [ -n "$devs" ]; then
        kb_info=$(printf '%s' "$devs" | jq -r '
            [
                (([.keyboards[]? | select(.main==true) | .active_keymap][0] // [.keyboards[]?.active_keymap][0] // "") | tostring | gsub("[\r\n]"; "")),
                (([.keyboards[]? | select(.main==true) | .layout][0] // [.keyboards[]?.layout][0] // "") | tostring | gsub("[\r\n]"; "")),
                (([.keyboards[]? | select(.main==true) | .variant][0] // [.keyboards[]?.variant][0] // "") | tostring | gsub("[\r\n]"; "")),
                (if ([.keyboards[]? | select(.main==true) | .capsLock][0] // false) then "1" else "0" end)
            ] | join("\n")
        ' 2>/dev/null || true)
        if [ -n "$kb_info" ]; then
            {
                IFS= read -r kb || true
                IFS= read -r kblayouts || true
                IFS= read -r kbvariants || true
                IFS= read -r caps || true
            } <<EOF
$kb_info
EOF
        fi
    fi
fi
if [ -z "$kblayouts" ] && [ -r /etc/X11/xorg.conf.d/00-keyboard.conf ]; then
    x11_kb=$(awk '
        /Option[[:space:]]+"XkbLayout"/ && l == "" { gsub(/"/, "", $3); l = $3 }
        /Option[[:space:]]+"XkbVariant"/ && v == "" { gsub(/"/, "", $3); v = $3 }
        END { printf "%s\n%s\n", l, v }
    ' /etc/X11/xorg.conf.d/00-keyboard.conf 2>/dev/null || true)
    {
        IFS= read -r kblayouts || true
        IFS= read -r kbvariants || true
    } <<EOF
$x11_kb
EOF
fi
if [ -z "$kblayouts" ] && [ -r /etc/vconsole.conf ]; then
    vc_kb=$(awk -F= '
        /^XKBLAYOUT=/ && l == "" { gsub(/"/, "", $2); l = $2 }
        /^XKBVARIANT=/ && v == "" { gsub(/"/, "", $2); v = $2 }
        END { printf "%s\n%s\n", l, v }
    ' /etc/vconsole.conf 2>/dev/null || true)
    {
        IFS= read -r kblayouts || true
        IFS= read -r kbvariants || true
    } <<EOF
$vc_kb
EOF
fi
if [ "$caps" != "1" ]; then
    for led in /sys/class/leds/*capslock/brightness; do
        [ -r "$led" ] || continue
        IFS= read -r val <"$led" 2>/dev/null || val=""
        if [ "$val" = "1" ]; then
            caps="1"
            break
        fi
    done
fi

has_startx=0
command -v startx >/dev/null 2>&1 && has_startx=1
has_orca=0
command -v orca >/dev/null 2>&1 && has_orca=1

exec_ok() {
    f=$1
    te=""
    ex=""
    parsed=$(awk '
        /^TryExec=/ && te == "" { te = substr($0, 9) }
        /^Exec=/ && ex == "" {
            val = substr($0, 6)
            sub(/^[[:space:]]+/, "", val)
            if (substr(val, 1, 1) == "\"") {
                val = substr(val, 2)
                sub(/".*/, "", val)
            } else if (substr(val, 1, 1) == "\047") {
                val = substr(val, 2)
                sub(/\047.*/, "", val)
            } else {
                sub(/[[:space:]].*/, "", val)
            }
            ex = val
        }
        END { printf "%s\n%s\n", te, ex }
    ' "$f" 2>/dev/null || true)
    {
        IFS= read -r te || true
        IFS= read -r ex || true
    } <<EOF
$parsed
EOF
    if [ -n "$te" ]; then
        case "$te" in /*) [ -x "$te" ] ;; *) command -v "$te" >/dev/null 2>&1 ;; esac
        return $?
    fi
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
    --argjson accounts "${accounts:-[]}" \
    --argjson profiles "${profiles:-[]}" \
    --argjson sessions "${sessions:-[]}" \
    '{hostname:$hostname,wifi:$wifi,eth:$eth,kb:$kb,kblayouts:$kblayouts,kbvariants:$kbvariants,caps:$caps,hasStartx:$hasStartx,hasOrca:$hasOrca,config:$config,state:$state,passwd:$passwd,accounts:$accounts,profiles:$profiles,sessions:$sessions}'
