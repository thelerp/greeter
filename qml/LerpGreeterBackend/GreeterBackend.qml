// Presentation-agnostic greetd backend consumed by greeter frontends.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Greetd
import "GreeterState.js" as GreeterState
import "SessionDiscovery.js" as SessionDiscovery
import "UserDiscovery.js" as UserDiscovery
import "GreeterSettings.js" as GreeterSettings
import "KeyboardLayouts.js" as KeyboardLayouts

Scope {
    id: backend

    readonly property var debugFlags: GreeterSettings.parseDebugFlags(function (k) {
        return Quickshell.env(k) || "";
    })
    readonly property bool preview: debugFlags.preview
    readonly property bool liveGreetd: !preview && Greetd.available

    readonly property string etcDir: Quickshell.env("LERP_GREETER_ETC") || "/etc/lerp-greeter"
    readonly property string cacheDir: Quickshell.env("LERP_GREETER_CACHE") || "/var/cache/lerp-greeter"
    readonly property string stateDir: Quickshell.env("LERP_GREETER_STATE") || "/var/lib/lerp-greeter"
    readonly property string waylandSessionsDir: Quickshell.env("LERP_GREETER_WAYLAND_SESSIONS") || "/usr/share/wayland-sessions"
    readonly property string xSessionsDir: Quickshell.env("LERP_GREETER_X_SESSIONS") || "/usr/share/xsessions"

    property var machine: GreeterState.createState("")
    property var config: GreeterSettings.parseConfig("")
    property var persisted: GreeterSettings.parseState("")

    property var users: []
    property int userIndex: -1
    property bool customUserMode: false
    property string customUsername: ""
    property var accountsSessions: ({})

    property var sessions: []
    property int sessionIndex: 0
    property bool hasStartx: false

    property string input: ""
    property string hostname: ""
    property string kbLayout: ""
    property string kbLayoutCode: ""
    property var kbLayouts: []
    property var allKbLayouts: KeyboardLayouts.buildCatalog([])
    property int wifiLevel: -1
    property bool ethernet: false
    property bool capsLock: false
    property bool engaged: false
    property bool leaving: false

    property var darkModeOverride: null
    property bool highContrast: false
    property bool reduceMotion: false
    property bool largeText: false
    property real zoomLevel: 1.0
    property bool oskOpen: false
    property bool hasOrca: false
    property bool screenReader: false

    property string pendingPowerAction: ""
    property date now: new Date()

    readonly property bool busy: GreeterState.isBusy(machine)
    readonly property bool echoInput: machine.echoResponse === true
    readonly property string errorMessage: machine.errorMessage || ""
    readonly property string infoMessage: machine.infoMessage || ""
    readonly property string promptMessage: machine.promptMessage || ""
    readonly property int failureCount: machine.failureCount || 0

    readonly property var activeUser: (!customUserMode && userIndex >= 0 && userIndex < users.length)
        ? users[userIndex] : null
    readonly property string activeUsername: customUserMode
        ? customUsername.trim()
        : (activeUser ? activeUser.username : "")
    readonly property string activeDisplayName: customUserMode
        ? (customUsername.trim() || "Other")
        : (activeUser ? activeUser.displayName : "")
    readonly property string activeAvatar: activeUser ? activeUser.avatar : ""
    readonly property string activeInitials: activeUser
        ? activeUser.initials
        : UserDiscovery.initialsFor(activeUsername || "?")
    readonly property var activeSession: (sessionIndex >= 0 && sessionIndex < sessions.length)
        ? sessions[sessionIndex] : null

    readonly property string wallpaper: (activeUser && activeUser.wallpaper)
        ? activeUser.wallpaper : config.defaultWallpaper
    readonly property string wallpaperVideo: (activeUser && activeUser.wallpaperVideo)
        ? activeUser.wallpaperVideo : config.defaultWallpaperVideo
    readonly property bool darkMode: darkModeOverride !== null
        ? (darkModeOverride === true)
        : (activeUser ? activeUser.darkMode : config.darkMode)
    readonly property bool use24h: activeUser ? activeUser.use24h : config.use24h
    readonly property var clockCfg: (activeUser && activeUser.clockCfg && Object.keys(activeUser.clockCfg).length > 0)
        ? activeUser.clockCfg : config.clockCfg
    readonly property string kbShortCode: KeyboardLayouts.shortCodeFor(kbLayoutCode || kbLayout)
    readonly property bool anyA11yActive: highContrast || largeText || reduceMotion || zoomLevel > 1.01 || oskOpen || screenReader

    function poke() {
        engaged = true;
        idleTimer.restart();
    }

    function applyResult(res) {
        machine = res.state;
        if (!res.action) return;

        switch (res.action.type) {
        case "cancelSession":
            if (liveGreetd) Greetd.cancelSession();
            else mockAuthTimer.stop();
            break;
        case "createSession":
            if (liveGreetd) Greetd.createSession(res.action.user);
            else startMockCreate();
            break;
        case "respond":
            if (liveGreetd) Greetd.respond(res.action.response);
            else startMockRespond(res.action.response);
            break;
        case "launch":
            beginLaunch();
            break;
        }
    }

    function selectUserByIndex(idx) {
        if (busy || idx < 0 || idx >= users.length) return;
        customUserMode = false;
        customUsername = "";
        userIndex = idx;
        input = "";
        var u = users[idx];
        applyResult(GreeterState.selectUser(machine, u.username));
        var preferredSession = persisted.lastSessions[u.username] || accountsSessions[u.username] || "";
        var si = SessionDiscovery.resolveDefaultIndex(sessions, preferredSession);
        if (si >= 0) sessionIndex = si;
        if (u.uiLanguage !== undefined) Qt.uiLanguage = u.uiLanguage || config.uiLanguage || "";
    }

    function enterCustomUserMode() {
        if (busy) return;
        customUserMode = true;
        input = "";
        applyResult(GreeterState.selectUser(machine, customUsername));
    }

    function setCustomUsername(name) {
        customUsername = name;
        machine = GreeterState.selectUser(machine, name).state;
    }

    function selectSession(idx) {
        if (idx >= 0 && idx < sessions.length) {
            sessionIndex = idx;
            persistState();
        }
    }

    function submit() {
        if (busy) return;
        var user = activeUsername;
        if (!user) {
            applyResult(GreeterState.beginAuth(machine, "", null));
            return;
        }
        if (machine.username !== user)
            applyResult(GreeterState.selectUser(machine, user));

        var payload = input;
        input = "";
        applyResult(GreeterState.submitInput(machine, payload));
    }

    function cancelAuth() {
        input = "";
        pendingPowerAction = "";
        applyResult(GreeterState.cancel(machine));
    }

    function beginLaunch() {
        leaving = true;
        persistState();
        launchTimer.restart();
    }

    function executeLaunch() {
        var sess = activeSession;
        var cmd = SessionDiscovery.resolveLaunchCommand(sess, hasStartx ? "startx" : "");
        var env = sess && sess.environment ? sess.environment : ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_CLASS=user"];
        if (liveGreetd) {
            Greetd.launch(cmd, env, true);
        } else {
            console.log("[greeter:preview] launch", JSON.stringify({ user: activeUsername, cmd: cmd, env: env }));
            Qt.quit();
        }
    }

    function exitPreview() {
        if (preview) Qt.quit();
    }

    function persistState() {
        if (preview) return;
        var next = GreeterSettings.parseState(persisted);
        if (activeUsername) {
            next.lastUser = activeUsername;
            if (activeSession && activeSession.id)
                next.lastSessions[activeUsername] = activeSession.id;
        }
        next.highContrast = highContrast;
        next.reduceMotion = reduceMotion;
        next.largeText = largeText;
        next.screenReader = screenReader;
        next.darkModeOverride = darkModeOverride;
        next.kbLayoutCode = kbLayoutCode;
        persisted = next;
        stateWriter.command = [
            "sh", "-c",
            'dir=$1; tmp="$dir/state.json.tmp.$$"; [ -d "$dir" ] && printf "%s" "$2" >"$tmp" && mv -f "$tmp" "$dir/state.json"',
            "lerp-greeter-state", backend.stateDir, GreeterSettings.serializeState(next)
        ];
        stateWriter.running = true;
    }

    function toggleDarkMode() {
        darkModeOverride = !darkMode;
        persistState();
    }

    function toggleHighContrast() {
        highContrast = !highContrast;
        persistState();
    }

    function toggleReduceMotion() {
        reduceMotion = !reduceMotion;
        persistState();
    }

    function toggleLargeText() {
        largeText = !largeText;
        persistState();
    }

    function toggleOsk() {
        oskOpen = !oskOpen;
    }

    function setZoomLevel(level) {
        var z = Number(level);
        if (!(z >= 1.0 && z <= 3.0)) z = 1.0;
        zoomLevel = z;
        if (!preview) {
            zoomProc.command = ["hyprctl", "keyword", "cursor:zoom_factor", z.toFixed(2)];
            zoomProc.running = true;
        }
    }

    function applyScreenReader(enabled) {
        if (preview) return;
        if (enabled && hasOrca) {
            if (!orcaProc.running) {
                orcaProc.command = ["orca", "--replace"];
                orcaProc.running = true;
            }
        } else if (orcaProc.running) {
            orcaProc.running = false;
        }
    }

    function toggleScreenReader() {
        if (!hasOrca && !preview) return;
        screenReader = !screenReader;
        applyScreenReader(screenReader);
        persistState();
    }

    function selectKeyboardLayout(code, variant) {
        var merged = KeyboardLayouts.ensureLayoutInList(kbLayouts, code, variant || "");
        if (merged.index < 0) return;
        kbLayouts = merged.list;
        allKbLayouts = KeyboardLayouts.buildCatalog(kbLayouts);
        var chosen = kbLayouts[merged.index];
        kbLayoutCode = chosen.code;
        kbLayout = chosen.label;
        persistState();
        if (preview) return;
        kbApplyProc.command = [
            "sh", "-c",
            'hyprctl --batch "keyword input:kb_layout $1; keyword input:kb_variant $2" >/dev/null 2>&1 || true; hyprctl switchxkblayout all "$3" >/dev/null 2>&1 || true',
            "lerp-greeter-kb", merged.layoutCsv, merged.variantCsv, String(merged.index)
        ];
        kbApplyProc.running = true;
    }

    function cycleKeyboardLayout() {
        if (kbLayouts.length > 1) {
            var cur = 0;
            for (var i = 0; i < kbLayouts.length; i++) {
                if (kbLayouts[i].code === kbLayoutCode) { cur = i; break; }
            }
            var next = kbLayouts[(cur + 1) % kbLayouts.length];
            selectKeyboardLayout(next.code, next.variant);
            return;
        }
        if (preview) {
            selectKeyboardLayout(kbLayoutCode === "ar" ? "us" : "ar", "");
            return;
        }
        kbSwitcher.running = true;
    }

    function requestPower(action) {
        if (!config.allowPowerActions) return;
        if (pendingPowerAction === action) {
            pendingPowerAction = "";
            if (preview) {
                console.log("[greeter:preview] power action:", action);
                return;
            }
            powerProc.command = ["systemctl", action];
            powerProc.running = true;
        } else {
            pendingPowerAction = action;
            powerResetTimer.restart();
        }
    }

    function checkCaps() {
        if (preview) return;
        if (!capsProc.running) capsProc.running = true;
    }

    function togglePreviewCaps() {
        if (preview) capsLock = !capsLock;
    }

    readonly property string discoveryScript: [
        'etc=$1; cache=$2; state=$3; wl=$4; xs=$5',
        'read_or_empty() { [ -r "$1" ] && cat "$1" 2>/dev/null || true; }',
        'host=$(cat /etc/hostname 2>/dev/null || uname -n 2>/dev/null || true)',
        'wifi=-1; eth=0',
        'if command -v nmcli >/dev/null 2>&1; then',
        '  sig=$(nmcli -t -f ACTIVE,SIGNAL dev wifi 2>/dev/null | awk -F: \'$1=="yes"{print $2; exit}\')',
        '  [ -n "$sig" ] && wifi=$sig',
        '  nmcli -t -f TYPE,STATE dev 2>/dev/null | grep -q "^ethernet:connected$" && eth=1',
        'fi',
        'kb=""; kblayouts=""; kbvariants=""; caps="0"',
        'if command -v hyprctl >/dev/null 2>&1; then',
        '  devs=$(hyprctl devices -j 2>/dev/null || true)',
        '  if [ -n "$devs" ]; then',
        '    kb=$(printf "%s" "$devs" | jq -r \'[.keyboards[]? | select(.main==true) | .active_keymap][0] // [.keyboards[]?.active_keymap][0] // ""\' 2>/dev/null || true)',
        '    kblayouts=$(printf "%s" "$devs" | jq -r \'[.keyboards[]? | select(.main==true) | .layout][0] // [.keyboards[]?.layout][0] // ""\' 2>/dev/null || true)',
        '    kbvariants=$(printf "%s" "$devs" | jq -r \'[.keyboards[]? | select(.main==true) | .variant][0] // [.keyboards[]?.variant][0] // ""\' 2>/dev/null || true)',
        '    caps=$(printf "%s" "$devs" | jq -r \'if ([.keyboards[]? | select(.main==true) | .capsLock][0] // false) then "1" else "0" end\' 2>/dev/null || printf "0")',
        '  fi',
        'fi',
        'if [ -z "$kblayouts" ] && [ -r /etc/X11/xorg.conf.d/00-keyboard.conf ]; then',
        '  kblayouts=$(awk \'/Option[[:space:]]+"XkbLayout"/{gsub(/"/,"",$3); print $3; exit}\' /etc/X11/xorg.conf.d/00-keyboard.conf 2>/dev/null || true)',
        '  kbvariants=$(awk \'/Option[[:space:]]+"XkbVariant"/{gsub(/"/,"",$3); print $3; exit}\' /etc/X11/xorg.conf.d/00-keyboard.conf 2>/dev/null || true)',
        'fi',
        'if [ -z "$kblayouts" ] && [ -r /etc/vconsole.conf ]; then',
        '  kblayouts=$(awk -F= \'/^XKBLAYOUT=/{gsub(/"/,"",$2); print $2; exit}\' /etc/vconsole.conf 2>/dev/null || true)',
        '  kbvariants=$(awk -F= \'/^XKBVARIANT=/{gsub(/"/,"",$2); print $2; exit}\' /etc/vconsole.conf 2>/dev/null || true)',
        'fi',
        'if [ "$caps" != "1" ]; then',
        '  grep -q \'^1$\' /sys/class/leds/*capslock/brightness 2>/dev/null && caps="1" || true',
        'fi',
        'has_startx=0; command -v startx >/dev/null 2>&1 && has_startx=1',
        'has_orca=0; command -v orca >/dev/null 2>&1 && has_orca=1',
        'exec_ok() {',
        '  f=$1',
        '  te=$(awk -F= \'/^TryExec=/{print substr($0, 9); exit}\' "$f" 2>/dev/null || true)',
        '  if [ -n "$te" ]; then',
        '    case "$te" in /*) [ -x "$te" ] ;; *) command -v "$te" >/dev/null 2>&1 ;; esac',
        '    return $?',
        '  fi',
        '  ex=$(awk -F= \'/^Exec=/{print substr($0, 6); exit}\' "$f" 2>/dev/null | awk \'{gsub(/^["\x27]|["\x27]$/, "", $1); print $1}\')',
        '  [ -n "$ex" ] || return 1',
        '  case "$ex" in /*) [ -x "$ex" ] ;; *) command -v "$ex" >/dev/null 2>&1 ;; esac',
        '}',
        'jq -n \\',
        '  --arg hostname "$host" \\',
        '  --arg wifi "$wifi" \\',
        '  --arg eth "$eth" \\',
        '  --arg kb "$kb" \\',
        '  --arg kblayouts "$kblayouts" \\',
        '  --arg kbvariants "$kbvariants" \\',
        '  --arg caps "$caps" \\',
        '  --arg hasStartx "$has_startx" \\',
        '  --arg hasOrca "$has_orca" \\',
        '  --arg config "$(read_or_empty "$etc/config.json")" \\',
        '  --arg state "$(read_or_empty "$state/state.json")" \\',
        '  --arg passwd "$(read_or_empty /etc/passwd)" \\',
        '  --argjson accounts "$(for f in /var/lib/AccountsService/users/*; do',
        '      [ -r "$f" ] || continue',
        '      u=$(basename "$f")',
        '      xsess=$(awk -F= \'/^(Session|XSession)=/{print $2; exit}\' "$f" 2>/dev/null || true)',
        '      [ -n "$xsess" ] && jq -n --arg u "$u" --arg s "$xsess" \'{user:$u,session:$s}\'',
        '    done | jq -s .)" \\',
        '  --argjson profiles "$(for d in "$cache"/users/*; do',
        '      [ -d "$d" ] || continue',
        '      u=$(basename "$d")',
        '      p=$(read_or_empty "$d/profile.json")',
        '      wp=""; for f in "$d"/wallpaper "$d"/wallpaper.*; do [ -r "$f" ] && { wp=$f; break; }; done',
        '      av=""; for f in "$d"/avatar "$d"/avatar.* "/var/lib/AccountsService/icons/$u"; do [ -r "$f" ] && { av=$f; break; }; done',
        '      jq -n --arg u "$u" --arg p "$p" --arg wp "$wp" --arg av "$av" \'{user:$u,profile:$p,wallpaper:$wp,avatar:$av}\'',
        '    done | jq -s .)" \\',
        '  --argjson sessions "$(for pair in "wayland:$wl" "wayland:/usr/local/share/wayland-sessions" "x11:$xs" "x11:/usr/local/share/xsessions"; do',
        '      t=${pair%%:*}; dir=${pair#*:}',
        '      [ -d "$dir" ] || continue',
        '      if [ "$t" = "x11" ] && [ "$has_startx" -eq 0 ]; then continue; fi',
        '      for f in "$dir"/*.desktop; do',
        '        [ -r "$f" ] || continue',
        '        exec_ok "$f" || continue',
        '        jq -n --arg path "$f" --arg type "$t" --arg text "$(cat "$f" 2>/dev/null || true)" \'{path:$path,type:$type,text:$text}\'',
        '      done',
        '    done | jq -s .)" \\',
        '  \'{hostname:$hostname,wifi:$wifi,eth:$eth,kb:$kb,kblayouts:$kblayouts,kbvariants:$kbvariants,caps:$caps,hasStartx:$hasStartx,hasOrca:$hasOrca,config:$config,state:$state,passwd:$passwd,accounts:$accounts,profiles:$profiles,sessions:$sessions}\''
    ].join("\n")

    property string mockStage: ""
    property string mockLastResponse: ""

    function startMockCreate() {
        mockStage = "create";
        mockAuthTimer.restart();
    }

    function startMockRespond(resp) {
        mockLastResponse = resp;
        mockStage = "respond";
        mockAuthTimer.restart();
    }

    function stepMock() {
        if (mockStage === "create") {
            applyResult(GreeterState.onAuthMessage(machine, "Password:", false, true, false));
        } else if (mockStage === "respond") {
            if (debugFlags.mockFail || mockLastResponse === "wrong")
                applyResult(GreeterState.onAuthFailure(machine, "Incorrect password"));
            else if (debugFlags.mock2fa && !machine.echoResponse)
                applyResult(GreeterState.onAuthMessage(machine, "Verification code:", false, true, true));
            else
                applyResult(GreeterState.onReadyToLaunch(machine));
        }
        mockLastResponse = "";
    }

    function loadPreviewFixtures() {
        hostname = "lerp-preview";
        kbLayouts = KeyboardLayouts.parseLayoutSpec("us,fr,ar", "");
        allKbLayouts = KeyboardLayouts.buildCatalog(kbLayouts);
        kbLayoutCode = "us";
        kbLayout = "English (US)";
        wifiLevel = 3;
        hasStartx = true;
        hasOrca = true;
        users = [
            {
                username: "alex",
                uid: 1000,
                displayName: "Alex Rivera",
                initials: "AR",
                avatar: "",
                wallpaper: "",
                wallpaperVideo: "",
                darkMode: true,
                variant: "classic",
                use24h: true,
                uiLanguage: "",
                clockCfg: {}
            }
        ];
        sessions = [
            {
                id: "hyprlerp",
                name: "Lerp",
                comment: "Lerp desktop session (hyprlerp)",
                command: ["hyprlerp-session"],
                sessionType: "wayland",
                environment: ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_CLASS=user", "XDG_CURRENT_DESKTOP=Hyprland", "DESKTOP_SESSION=hyprlerp"]
            },
            {
                id: "gnome",
                name: "GNOME",
                comment: "This session logs you into GNOME",
                command: ["gnome-session"],
                sessionType: "wayland",
                environment: ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_CLASS=user", "XDG_CURRENT_DESKTOP=GNOME", "DESKTOP_SESSION=gnome"]
            },
            {
                id: "plasma",
                name: "Plasma (Wayland)",
                comment: "Plasma by KDE",
                command: ["startplasma-wayland"],
                sessionType: "wayland",
                environment: ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_CLASS=user", "XDG_CURRENT_DESKTOP=KDE", "DESKTOP_SESSION=plasma"]
            },
            {
                id: "hyprland",
                name: "Hyprland",
                comment: "Stock Hyprland fallback",
                command: ["Hyprland"],
                sessionType: "wayland",
                environment: ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_CLASS=user", "XDG_CURRENT_DESKTOP=Hyprland", "DESKTOP_SESSION=hyprland"]
            }
        ];
        selectUserByIndex(0);
    }

    function applyDiscovery(rawJson) {
        var doc = GreeterSettings.jsonObject(rawJson);
        config = GreeterSettings.parseConfig(doc.config || "");
        persisted = GreeterSettings.parseState(doc.state || "");
        highContrast = persisted.highContrast;
        reduceMotion = persisted.reduceMotion;
        largeText = persisted.largeText;
        darkModeOverride = persisted.darkModeOverride;
        hasStartx = doc.hasStartx === "1";
        hasOrca = doc.hasOrca === "1";
        screenReader = persisted.screenReader && hasOrca;
        if (screenReader) applyScreenReader(true);

        hostname = (doc.hostname || "").trim();
        capsLock = doc.caps === "1";
        wifiLevel = GreeterSettings.wifiLevel(doc.wifi || "-1");
        ethernet = doc.eth === "1";

        var parsedKbs = KeyboardLayouts.parseLayoutSpec(doc.kblayouts || "", doc.kbvariants || "");
        if (parsedKbs.length === 0) parsedKbs = KeyboardLayouts.parseLayoutSpec("us", "");
        kbLayouts = parsedKbs;
        allKbLayouts = KeyboardLayouts.buildCatalog(kbLayouts);
        kbLayout = (doc.kb || "").trim();
        var matched = KeyboardLayouts.lookupByName(kbLayout);
        kbLayoutCode = matched ? matched.code : (kbLayouts.length > 0 ? kbLayouts[0].code : "us");
        if (!kbLayout && kbLayouts.length > 0) kbLayout = kbLayouts[0].label;

        if (persisted.kbLayoutCode && persisted.kbLayoutCode !== kbLayoutCode) {
            selectKeyboardLayout(persisted.kbLayoutCode, "");
        }

        var acctMap = {};
        var accts = Array.isArray(doc.accounts) ? doc.accounts : [];
        for (var a = 0; a < accts.length; a++) {
            if (accts[a] && accts[a].user && accts[a].session)
                acctMap[accts[a].user] = accts[a].session;
        }
        accountsSessions = acctMap;

        var profileMap = {};
        var profs = Array.isArray(doc.profiles) ? doc.profiles : [];
        for (var i = 0; i < profs.length; i++) {
            var entry = profs[i];
            if (!entry || !entry.user) continue;
            var parsed = GreeterSettings.jsonObject(entry.profile || "");
            if (!parsed.wallpaper && entry.wallpaper) parsed.wallpaper = entry.wallpaper;
            if (!parsed.avatar && entry.avatar) parsed.avatar = entry.avatar;
            profileMap[entry.user] = parsed;
        }

        var found = UserDiscovery.parsePasswd(doc.passwd || "", { lastUser: persisted.lastUser });
        users = found.map(function (u) {
            return UserDiscovery.mergeProfile(u, profileMap[u.username]);
        });

        var parsedSessions = [];
        var rawSessions = Array.isArray(doc.sessions) ? doc.sessions : [];
        for (var k = 0; k < rawSessions.length; k++) {
            var s = rawSessions[k];
            if (!s) continue;
            var sess = SessionDiscovery.parseDesktopEntry(s.text || "", s.path || "", s.type || "wayland");
            if (sess) parsedSessions.push(sess);
        }
        sessions = SessionDiscovery.sortSessions(parsedSessions);

        if (users.length > 0) {
            selectUserByIndex(0);
        } else {
            enterCustomUserMode();
            sessionIndex = SessionDiscovery.resolveDefaultIndex(sessions, "");
        }
        if (config.uiLanguage) Qt.uiLanguage = config.uiLanguage;
    }

    Connections {
        target: Greetd
        enabled: backend.liveGreetd

        function onAuthMessage(message, error, responseRequired, echoResponse) {
            backend.applyResult(GreeterState.onAuthMessage(backend.machine, message, error, responseRequired, echoResponse));
        }
        function onAuthFailure(message) {
            backend.input = "";
            backend.applyResult(GreeterState.onAuthFailure(backend.machine, message));
        }
        function onReadyToLaunch() {
            backend.applyResult(GreeterState.onReadyToLaunch(backend.machine));
        }
        function onLaunched() {
            backend.applyResult(GreeterState.onLaunched(backend.machine));
        }
        function onError(errMsg) {
            backend.input = "";
            backend.applyResult(GreeterState.onError(backend.machine, errMsg));
        }
    }

    Connections {
        target: Hyprland
        enabled: !backend.preview

        function onRawEvent(event) {
            if (event.name === "activelayout") {
                var parts = String(event.data || "").split(",");
                if (parts.length >= 2) {
                    var name = parts[parts.length - 1].trim();
                    backend.kbLayout = name;
                    var matched = KeyboardLayouts.lookupByName(name);
                    if (matched) backend.kbLayoutCode = matched.code;
                }
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: true
        onTriggered: backend.now = new Date()
    }

    Timer {
        id: idleTimer
        interval: 20000
        running: false
        onTriggered: {
            if (!backend.busy && backend.input.length === 0)
                backend.engaged = false;
        }
    }

    Timer {
        id: launchTimer
        interval: backend.reduceMotion ? 30 : 280
        running: false
        onTriggered: backend.executeLaunch()
    }

    Timer {
        id: mockAuthTimer
        interval: 260
        running: false
        onTriggered: backend.stepMock()
    }

    Timer {
        id: powerResetTimer
        interval: 4000
        running: false
        onTriggered: backend.pendingPowerAction = ""
    }

    Process {
        id: discoveryProc
        command: [
            "sh", "-c", backend.discoveryScript, "lerp-greeter-discover",
            backend.etcDir, backend.cacheDir, backend.stateDir,
            backend.waylandSessionsDir, backend.xSessionsDir
        ]
        stdout: StdioCollector {
            onStreamFinished: backend.applyDiscovery(text)
        }
    }

    Process {
        id: capsProc
        command: [
            "sh", "-c",
            'if command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then ' +
            '  c=$(hyprctl devices -j 2>/dev/null | jq -r \'if ([.keyboards[]? | select(.main==true) | .capsLock][0] // false) then "1" else "0" end\' 2>/dev/null || true); ' +
            '  if [ "$c" = "1" ] || [ "$c" = "0" ]; then printf "%s\\n" "$c"; exit 0; fi; ' +
            'fi; ' +
            'grep -q "^1$" /sys/class/leds/*capslock/brightness 2>/dev/null && echo 1 || echo 0'
        ]
        stdout: StdioCollector {
            onStreamFinished: backend.capsLock = text.trim() === "1"
        }
    }

    Process {
        id: kbSwitcher
        command: ["hyprctl", "switchxkblayout", "all", "next"]
    }

    Process { id: kbApplyProc }
    Process { id: zoomProc }
    Process { id: orcaProc }
    Process { id: stateWriter }
    Process { id: powerProc }

    Component.onCompleted: {
        if (backend.preview) {
            backend.loadPreviewFixtures();
        } else {
            discoveryProc.running = true;
            backend.checkCaps();
        }
    }
}
