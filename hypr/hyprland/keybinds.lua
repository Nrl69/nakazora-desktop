-- Shortcuts. "island:..." are actions of the shell. Adapted from Caelestia (GPL-3.0).
local vars = require("variables")
local fn   = require("utils.functions")

-- Flags
local locked           = { locked = true }          -- works on the lock screen too
local mouse            = { mouse = true }
local release          = { release = true }
local repeating        = { repeating = true }
local locked_repeating = { locked = true, repeating = true }

-- bind(KEYS, DESCRIPTION, ACTION, FLAGS): KEYS is one shortcut or a list of them. Settings → Keybinds shows
-- the description.
local function bind(keys, description, action, flags)
    if type(keys) == "string" then keys = { keys } end
    for _, key in ipairs(keys) do
        local options = { description = description }
        for name, value in pairs(flags or {}) do
            -- scrolling is never key-repeated
            if not (name == "repeating" and key:lower():find("mouse", 1, true)) then options[name] = value end
        end
        hl.bind(key, action, options)
    end
end

local function shell(action) return hl.dsp.global("island:" .. action) end
local run = hl.dsp.exec_cmd
local window, group = hl.dsp.window, hl.dsp.group

-- Shell
bind("SUPER + SUPER_L",            "Launcher (tap Super)",       shell("launcher"), release)
bind("SUPER + N",                  "Control centre",             shell("control"))
bind("SUPER + K",                  "Media centre",               shell("player"))
bind("SUPER + O",                  "Settings",                   shell("settings"))
bind("SUPER + V",                  "Clipboard history",          shell("clipboard"))
bind("SUPER + S",                  "Screenshot: pick an area, window or screen", shell("snip"))
bind("SUPER + SHIFT + W",          "Wallpaper picker",           shell("wallpaper"))
bind("SUPER + SHIFT + C",          "Colour picker",              run("hyprpicker -a"))
bind("CTRL + ALT + C",             "Clear all notifications",    shell("clearNotifs"), locked)
bind("SUPER + L",                  "Lock the screen",            shell("lock"))
bind("SUPER + SHIFT + L",          "Sleep",                      run(vars.sleepCmd), locked)
bind("CTRL + ALT + Delete",        "Power menu",                 shell("power"))
bind("CTRL + SUPER + ALT + R",     "Restart the shell",          run(vars.root .. "/bin/nakazora-shell restart"), release)
bind("CTRL + SUPER + SHIFT + R",   "Stop the shell",             run(vars.root .. "/bin/nakazora-shell stop"), release)
-- Hyprland keeps the screen locked when the shell stops while it is locked
bind("SUPER + ALT + L",            "Start the shell and lock the screen",
     run(vars.root .. "/bin/nakazora-shell; sleep 1; " .. vars.root .. "/bin/nakazora ipc island lock"), locked)

-- Apps
bind("SUPER + T",                  "Terminal",                   run(vars.terminal))
bind("SUPER + W",                  "Browser",                    run(vars.browser))
bind("SUPER + E",                  "Files",                      run(vars.fileExplorer))
bind("CTRL + SHIFT + Escape",      "Monitor",                    run(vars.systemMonitor))
bind("CTRL + ALT + V",             "Sound settings",             run(vars.audioSettings))

-- Windows
bind("SUPER + Q",                  "Close the window",           window.close())
bind("SUPER + F",                  "Full screen",                window.fullscreen({ mode = "fullscreen" }))
bind("SUPER + ALT + F",            "Fill the screen, keep the bar", window.fullscreen({ mode = "maximized" }))
bind("SUPER + ALT + Space",        "Float the window",           window.float())
bind("SUPER + P",                  "Keep a floating window on every workspace", window.pin())
bind({ "SUPER + Z", "SUPER + mouse:272" }, "Drag the window",    window.drag(), mouse)
bind({ "SUPER + X", "SUPER + mouse:273" }, "Resize the window",  window.resize(), mouse)
for _, side in ipairs({ "left", "right", "up", "down" }) do
    bind("SUPER + " .. side,         "Go to the window: " .. side, hl.dsp.focus({ direction = side }))
    bind("SUPER + SHIFT + " .. side, "Move the window: " .. side,  window.move({ direction = side }))
end
bind({ "SUPER + Minus", "SUPER + ALT + Left" },         "Narrower", fn.resize_active_window(-10, 0), repeating)
bind({ "SUPER + Equal", "SUPER + ALT + Right" },        "Wider",    fn.resize_active_window(10, 0), repeating)
bind({ "SUPER + SHIFT + Minus", "SUPER + ALT + Up" },   "Shorter",  fn.resize_active_window(0, -10), repeating)
bind({ "SUPER + SHIFT + Equal", "SUPER + ALT + Down" }, "Taller",   fn.resize_active_window(0, 10), repeating)
bind("CTRL + SUPER + Backslash",   "Centre the window",          window.center())
bind("CTRL + SUPER + ALT + Backslash", "Centre the window at a medium size", function()
    hl.dispatch(window.resize(fn.resize_by_screen(55, 70)))
    hl.dispatch(window.center())
end)
bind("SUPER + ALT + Backslash",    "Picture in picture",         function()
    local active = hl.get_active_window()
    if not active then return end
    if not active.floating then hl.dispatch(window.float()) end
    for _, action in ipairs(fn.move_actions(active) or {}) do hl.dispatch(action) end
    hl.dispatch(window.pin({ action = "on", window = "address:" .. active.address }))
end)

-- Windows as tabs of one window
bind("ALT + TAB",                  "Next window",                window.cycle_next(), repeating)
bind("SHIFT + ALT + TAB",          "Previous window",            window.cycle_next({ next = false }), repeating)
bind("SUPER + Comma",              "Make a tab group",           group.toggle())
bind("CTRL + ALT + TAB",           "Next tab",                   group.next(), repeating)
bind("CTRL + SHIFT + ALT + TAB",   "Previous tab",               group.prev(), repeating)
bind("SUPER + U",                  "Take the window out of its tab group", window.move({ out_of_group = true }))
bind("SUPER + SHIFT + Comma",      "Lock the tab group",         group.lock())

-- Workspaces. Ctrl counts in tens: Ctrl+Super+2 is workspaces 11 to 20
for i = 1, 10 do
    local key = tostring(i % 10)
    bind("SUPER + " .. key,              "Workspace " .. i,                         fn.wsaction("focus", "", i))
    bind("SUPER + ALT + " .. key,        "Move the window to workspace " .. i,      fn.wsaction("move", "", i))
    bind("CTRL + SUPER + " .. key,       "Ten workspaces: group " .. i,             fn.wsaction("focus", "group", i))
    bind("CTRL + SUPER + ALT + " .. key, "Move the window to workspace group " .. i, fn.wsaction("move", "group", i))
end
bind({ "SUPER + mouse_up", "CTRL + SUPER + Left", "SUPER + Page_Up" }, "Previous workspace",
     hl.dsp.focus({ workspace = "-1" }), repeating)
bind({ "SUPER + mouse_down", "CTRL + SUPER + Right", "SUPER + Page_Down" }, "Next workspace",
     hl.dsp.focus({ workspace = "+1" }), repeating)
bind("CTRL + SUPER + mouse_up",    "Ten workspaces back",        hl.dsp.focus({ workspace = "-10" }))
bind("CTRL + SUPER + mouse_down",  "Ten workspaces on",          hl.dsp.focus({ workspace = "+10" }))
bind({ "SUPER + ALT + mouse_up", "SUPER + ALT + Page_Up", "CTRL + SUPER + SHIFT + Left" },
     "Move the window to the previous workspace", window.move({ workspace = "-1" }), repeating)
bind({ "SUPER + ALT + mouse_down", "SUPER + ALT + Page_Down", "CTRL + SUPER + SHIFT + Right" },
     "Move the window to the next workspace", window.move({ workspace = "+1" }), repeating)
bind("SUPER + grave",              "Show or hide the scratchpad", fn.toggle_scratchpad)
bind({ "SUPER + ALT + S", "CTRL + SUPER + SHIFT + Up" }, "Put the window on the scratchpad",
     window.move({ workspace = "special:special" }))
bind("CTRL + SUPER + SHIFT + Down", "Take the window off the scratchpad", window.move({ workspace = "e+0" }))

-- Media, volume and brightness. The shell shows the slider by itself when the volume changes.
local sink = "@DEFAULT_AUDIO_SINK@"
local unmute = "wpctl set-mute " .. sink .. " 0; "
bind({ "XF86AudioPlay", "XF86AudioPause", "CTRL + SUPER + Space" }, "Play or pause", shell("mediaToggle"), locked)
bind({ "XF86AudioNext", "CTRL + SUPER + Equal" },     "Next song",      shell("mediaNext"), locked)
bind({ "XF86AudioPrev", "CTRL + SUPER + Minus" },     "Previous song",  shell("mediaPrev"), locked)
bind({ "XF86AudioStop", "CTRL + SUPER + Backspace" }, "Stop the music", shell("mediaStop"), locked)
bind("XF86AudioRaiseVolume",       "Louder",                     run(unmute .. "wpctl set-volume -l " .. (vars.volumeMax / 100)
     .. " " .. sink .. " " .. vars.volumeStep .. "%+"), locked_repeating)
bind("XF86AudioLowerVolume",       "Quieter",                    run(unmute .. "wpctl set-volume " .. sink .. " " .. vars.volumeStep
     .. "%-"), locked_repeating)
bind({ "XF86AudioMute", "SUPER + SHIFT + M" }, "Mute",           run("wpctl set-mute " .. sink .. " toggle"), locked)
bind("XF86AudioMicMute",           "Mute the microphone",        run("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), locked)
bind("XF86MonBrightnessUp",        "Brighter",                   shell("brightnessUp"), locked_repeating)
bind("XF86MonBrightnessDown",      "Darker",                     shell("brightnessDown"), locked_repeating)
