-- Values used by several files.
local scheme = require("scheme.current")

local root = os.getenv("HOME") .. "/.local/share/nakazora/current"

-- Everything that keeps running starts in its own systemd unit instead of inside Hyprland's, so a crash or
-- an out-of-memory kill takes only that app. Apps go to the app slice, the shell and its helpers to the
-- background slice, which is stopped before Hyprland at logout.
local run    = root .. "/bin/nakazora-run "
local app    = run .. "app-graphical.slice "
local daemon = run .. "background-graphical.slice "

return {
    root                       = root,
    appLauncher                = app,
    daemonLauncher             = daemon,

    -- Apps opened by the shortcuts
    terminal                   = app .. root .. "/bin/nakazora-terminal",
    browser                    = app .. root .. "/bin/nakazora browser",
    fileExplorer               = app .. root .. "/bin/starfiles",
    systemMonitor              = app .. root .. "/bin/nakazora-monitor",
    audioSettings              = app .. "pavucontrol",

    -- Blur
    blurEnabled                = true,
    blurSpecialWs              = false,
    blurPopups                 = true,
    blurInputMethods           = true,
    blurSize                   = 8,
    blurPasses                 = 2,
    blurXray                   = false,

    -- Shadow
    shadowEnabled              = true,
    shadowRange                = 15,
    shadowRenderPower          = 4,
    shadowColour               = "rgba(" .. scheme.inversePrimary .. "10)",

    -- Gaps
    workspaceGaps              = 20,
    windowGapsIn               = 5,
    windowGapsOut              = 10,
    singleWindowGapsOut        = 20,

    -- Windows
    windowOpacity              = 0.95,
    windowRounding             = 15,
    windowBorderSize           = 1,
    activeWindowBorderColour   = "rgba(" .. scheme.primary .. "e6)",
    inactiveWindowBorderColour = "rgba(" .. scheme.onSurfaceVariant .. "11)",

    volumeStep                 = 10,
    volumeMax                  = 100,
    sleepCmd                   = "systemctl suspend",
}
