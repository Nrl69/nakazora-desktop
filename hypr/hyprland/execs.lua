local fn   = require("utils.functions")
local vars = require("variables")

hl.on("hyprland.start", function()
    -- Keyring
    hl.exec_cmd("gnome-keyring-daemon --start --components=secrets")
    -- Password prompts for apps that need admin rights come from the shell itself.

    -- Clipboard history (Super+V)
    hl.exec_cmd(vars.daemonLauncher .. "wl-paste --type text --watch cliphist store")
    hl.exec_cmd(vars.daemonLauncher .. "wl-paste --type image --watch cliphist store")

    -- Cursor theme and size from the Settings window, for Hyprland and for GTK apps
    hl.exec_cmd('hyprctl setcursor "$XCURSOR_THEME" "$XCURSOR_SIZE"; '
        .. 'gsettings set org.gnome.desktop.interface cursor-theme "$XCURSOR_THEME"; '
        .. 'gsettings set org.gnome.desktop.interface cursor-size "$XCURSOR_SIZE"')

    -- Shell (bar, dock, launcher, notifications, lock, idle, settings). "watch" goes back to the previous
    -- version if a freshly updated one doesn't start.
    hl.exec_cmd(vars.root .. "/bin/nakazora-shell")
    hl.exec_cmd(vars.daemonLauncher .. vars.root .. "/bin/nakazora watch")

    -- A hidden terminal, so Super+T opens a window of a running one at once
    hl.exec_cmd(vars.terminal .. " --start-as=hidden")

    -- Looks for updates, and records the app history that Nakazora Monitor shows
    hl.exec_cmd("systemctl --user start nakazora-update.timer nakazora-monitor-record.timer")
end)

-- Resizer listeners
local function apply_resizer_rules(win)
    local float_center = {
        hl.dsp.window.float({ action = "on", window = win }),
        hl.dsp.window.center({ window = win }),
    }
    local pip_actions = fn.move_actions(win) or {}

    -- Bitwarden
    fn.resizer(win, "Bitwarden", 20, 54, float_center, true, "class")                                       -- Native app
    fn.resizer(win, "^Extension: %(Bitwarden Password Manager%) %- Bitwarden", 20, 54, float_center, false) -- Firefox
    fn.resizer(win, "nngceckbapebfimnlniiiahkandclblb", 20, 54, float_center, true, "class")                -- Chromium

    -- Picture in picture
    fn.resizer(win, "Picture[- ]in[- ][Pp]icture", 0, 0, pip_actions, false)
end

hl.on("window.title", apply_resizer_rules)
hl.on("window.open", apply_resizer_rules)

-- Works around a Hyprland bug (seen in 0.57.2): a window dragged with Super while the workspace changes is
-- marked "suspended", and nothing clears the mark once it lands on the visible workspace. Qt apps then stop
-- drawing until the workspace is switched away and back. A resize by zero clears the mark and changes
-- nothing else.
hl.on("window.move_to_workspace", function(win)
    local addr = "address:" .. win.address
    hl.timer(function()
        local w = hl.get_window(addr)
        -- not w.hidden: the resize also un-hides, so leave windows Hyprland hid on purpose (e.g. swallowed ones)
        if w and w.mapped and not w.hidden and w.fullscreen == 0 and w.workspace and w.workspace.visible then
            hl.dispatch(hl.dsp.window.resize({ x = 0, y = 0, relative = true, window = addr }))
        end
    end, { timeout = 10, type = "oneshot" })
end)
