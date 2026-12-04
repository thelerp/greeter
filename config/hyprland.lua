-- Minimal locked-down Hyprland configuration for LerpGreeter (runs as `greeter`).

local etc_dir = os.getenv("LERP_GREETER_ETC") or "/etc/lerp-greeter"
local runner = os.getenv("LERP_GREETER_RUN") or "/usr/local/bin/lerp-greeter-run"

hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

hl.config({
    general = {
        gaps_in = 0,
        gaps_out = 0,
        border_size = 0,
    },
    decoration = {
        rounding = 0,
        blur = { enabled = false },
        shadow = { enabled = false },
    },
    animations = {
        enabled = false,
    },
    input = {
        follow_mouse = 1,
        sensitivity = 0,
        accel_profile = "flat",
        touchpad = {
            natural_scroll = true,
            tap_to_click = true,
            disable_while_typing = true,
        },
    },
    cursor = {
        no_warps = true,
        no_hardware_cursors = true,
    },
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        disable_autoreload = true,
        force_default_wallpaper = 0,
        focus_on_activate = true,
        disable_watchdog_warning = true,
    },
    -- VFR is enabled by default; Hyprland 0.57 moved it from misc.vfr to debug.vfr.
    debug = {
        vfr = true,
    },
})

-- Auto-detect system XKB layout from X11 keyboard config or vconsole.conf before user overrides.
local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local kb_layout, kb_variant
local x11_kb = read_file("/etc/X11/xorg.conf.d/00-keyboard.conf")
if x11_kb then
    kb_layout = x11_kb:match('Option%s+"XkbLayout"%s+"([^"]+)"')
    kb_variant = x11_kb:match('Option%s+"XkbVariant"%s+"([^"]+)"')
end
if not kb_layout or kb_layout == "" then
    local vc = read_file("/etc/vconsole.conf")
    if vc then
        kb_layout = vc:match('XKBLAYOUT="?([^"%s]+)"?')
        kb_variant = vc:match('XKBVARIANT="?([^"%s]+)"?')
    end
end
if kb_layout and kb_layout ~= "" then
    hl.config({
        input = {
            kb_layout = kb_layout,
            kb_variant = kb_variant or "",
        },
    })
end

-- Optional system overrides synced from the user's monitor/input configuration.
pcall(dofile, etc_dir .. "/monitors.lua")
pcall(dofile, etc_dir .. "/input.lua")

hl.on("hyprland.start", function()
    hl.exec_cmd("sh '" .. runner:gsub("'", "'\\''") .. "'")
end)
