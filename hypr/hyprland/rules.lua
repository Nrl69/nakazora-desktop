local vars = require("variables")

-- Tags an array of window matches. If `field` is given, matches should be an
-- array of strings. Otherwise, it should be an array of tables.
local function tagged_rule(tag, matches, field)
    for _, match in ipairs(matches) do
        if field then
            local table = {}
            table[field] = match
            match = table
        end
        hl.window_rule({ match = match, tag = "+" .. tag })
    end
end

local function create_tag(tag, rules)
    local rule = { match = { tag = tag } }
    for k, v in pairs(rules) do
        rule[k] = v
    end
    hl.window_rule(rule)
end

-- All tags
local opaque_tag = "opaque"
local float_tag = "float"
local float_60_70_tag = "float_60_70"
local float_70_80_tag = "float_70_80"
local float_50_60_tag = "float_50_60"
local game_tag = "game"
local xwl_popup_tag = "xwl_popup"


----------------------
---- Window rules ----
----------------------

-- Apply default opacity to all windows except fullscreen
hl.window_rule({ match = { fullscreen = false }, opacity = vars.windowOpacity .. " override" })
hl.window_rule({ match = { class = "kitty" }, suppress_event = "maximize" })

-- Nakazora Files file dialogs (Open/Save from other apps, titled "Nakazora Files — ...") float and centre; its normal window tiles
hl.window_rule({ match = { class = "starfiles", title = "^Nakazora Files — .*" }, float = true, center = true, size = { "monitor_w*0.62", "monitor_h*0.75" } })
-- Its archive window (titled "<archive> — Archive") floats in the middle at the size it remembers, instead of splitting the workspace
hl.window_rule({ match = { class = "starfiles", title = ".* — Archive$" }, float = true, center = true })

-- Image viewer (qimgv) and VLC float in the middle like Windows' Photos and Media Player (qimgv sizes its window to the picture)
hl.window_rule({ match = { class = "qimgv" }, float = true, center = true, size = { 1100, 740 } })
-- Nakazora View floats in the middle; it sizes its window to the picture or video before it appears
hl.window_rule({ match = { class = "starview" }, float = true, center = true })
-- VLC: only the player window gets a size and is centred. Its seek-bar time tooltip is a window of the same
-- class, and a forced size would turn it into a large transparent window that swallows clicks.
hl.window_rule({ match = { class = "^(vlc|org.videolan.VLC)$" }, float = true })
hl.window_rule({ match = { class = "^(vlc|org.videolan.VLC)$", title = "^(.* - )?VLC media player$" }, center = true })

-- Center all floating windows except xwayland windows (xwayland popups count as windows)
hl.window_rule({ match = { float = true, xwayland = false }, center = true })

-- Picture in picture (move and resize done via resizer in execs.lua)
hl.window_rule({
    match             = { title = "Picture(-| )in(-| )[Pp]icture" },
    move              = "(monitor_w*0.98-window_w) (monitor_h*0.97-window_h)", -- Initial move so window doesn't jump so much
    pin               = true,
    float             = true,
    keep_aspect_ratio = true,
})


----------------------
---- Tagged rules ----
----------------------

-- Opaque apps
tagged_rule(opaque_tag, {
    "foot",                          -- Terminal
    "equibop",                       -- Discord client
    "org.quickshell",                -- Quickshell
    "feh|imv|swappy|qimgv|starview", -- Image viewers
    "krita|gimp|inkscape|darktable", -- Image editors
    "resolve|kdenlive|shotcut|vlc",  -- Video editors and players
    "blender|godot",                 -- 3D editors
}, "class")


-- Floating apps
tagged_rule(float_tag, {
    "guifetch",                           -- System info
    "yad|zenity",                         -- Dialogs
    "wev",                                -- Input detector
    "org.gnome.FileRoller|file-roller",   -- Archive manager
    "[Xx]archiver",                       -- Archive manager
    "blueman-manager",                    -- Bluetooth GUI
    "com.github.GradienceTeam.Gradience", -- GTK themer (deprecated)
    "feh|imv|swappy",                     -- Image viewers
    "org.quickshell",                     -- Quickshell
}, "class")
tagged_rule(float_tag, {
    "File (Operation|Upload)( Progress)?", -- File manager operation progress (upload, move, copy, etc)
    ".* Properties",                       -- File properties
    "^Properties$|^Preferences$|.* Preferences$", -- Dialogs of other apps that carry no app name in the title
    'Rename ".*"',                         -- File renaming
}, "title")


-- Sized floaters
-- 60% x 70%
tagged_rule(float_60_70_tag, {
    "(Select|Open)( a)? (File|Folder)(s)?", -- File dialogs
    "Save As",                              -- Save dialogs
}, "title")
tagged_rule(float_60_70_tag, {
    { title = "(Save|Export) Image", class = "gimp" }, -- GIMP export/save
})
tagged_rule(float_60_70_tag, {
    "org.freedesktop.impl.portal.desktop.kde|xdg-desktop-portal-gtk", -- Open and save dialogs of other apps
}, "class")
tagged_rule(float_60_70_tag, {
    "org.pulseaudio.pavucontrol|com.saivert.pwvucontrol", -- Audio control
    "yad-icon-browser",                                   -- GTK icon browser
}, "class")

-- 70% x 80%
tagged_rule(float_70_80_tag, {
    "org.gnome.Settings", -- System settings
}, "class")

-- 50% x 60%
tagged_rule(float_50_60_tag, {
    "nwg-look",              -- GTK theme manager
    "system-config-printer", -- Printer config
}, "class")


-- Games
tagged_rule(game_tag, {
    "steam_app_[0-9]+",  -- Steam games
    "steam_app_default", -- Lutris games
    "gamescope",         -- Gamescope
}, "class")


-- Xwayland popups
tagged_rule(xwl_popup_tag, {
    { xwayland = true, title = "win[0-9]+" },
    { xwayland = true, title = "",         class = "", initial_title = "", initial_class = "" }
})



-----------------------
---- Per app rules ----
-----------------------

-- Steam
-- every Steam window floats (game Properties, Friends List, settings, sign-in...) except the main "Steam" window,
-- which keeps tiling; games have their own class (steam_app_*) and are untouched
tagged_rule(float_tag, { { class = "steam", title = "^(|[^S].*|S|S[^t].*|St|St[^e].*|Ste|Ste[^a].*|Stea|Stea[^m].*|Steam.+)$" } }) -- any title but exactly "Steam" (no lookahead in the regex engine)
tagged_rule(xwl_popup_tag, { { class = "steam", title = "" } })

-- Ueberzugpp
hl.window_rule({ match = { class = "ueberzugpp_.*" }, float = true, no_initial_focus = true })

-- Games outside Steam. The game rule makes them opaque, allows tearing and keeps the screen on; the shell's
-- game mode looks for the same tag.
for _, class in ipairs({
    "osu!.exe", "osu!", "org.vinegarhq.Sober", "pcsx2-qt", "rpcs3", "^com\\.mojang\\.minecraft$", "^Minecraft.*",
}) do
    hl.window_rule({ match = { class = class }, tag = "+game" })
end

-- Settings window. The shell draws its opening animation and border itself, so Hyprland's are off. The window picks its
-- own size, and switches the blur on once it is fully open (shell/modules/settings/SettingsWindow.qml).
hl.window_rule({ match = { title = "^Nakazora Settings$" }, float = true, center = true,
    no_anim = true, border_size = 0, no_shadow = true, no_blur = true })

-- Minecraft launcher consoles
tagged_rule(float_tag, {
    { class = "com-atlauncher-App", title = "ATLauncher Console" },
    { class = "PandoraLauncher",    title = "Minecraft Game Output" },
})


-------------------------
---- Tag definitions ----
-------------------------
-- These have to come after all uses of window tagging.

create_tag(opaque_tag, { opaque = true })
create_tag(float_tag, { float = true })
create_tag(float_50_60_tag, { float = true, size = "(monitor_w*0.5) (monitor_h*0.6)", center = true })
create_tag(float_60_70_tag, { float = true, size = "(monitor_w*0.6) (monitor_h*0.7)", center = true })
create_tag(float_70_80_tag, { float = true, size = "(monitor_w*0.7) (monitor_h*0.8)", center = true })
create_tag(game_tag, { opaque = true, immediate = true, idle_inhibit = "always" })
create_tag(xwl_popup_tag, {
    no_dim = true,
    no_shadow = true,
    no_blur = true,
    opaque = true,
    rounding = math.min(10, vars.windowRounding), -- Popups are usually small, so we want to limit the rounding
})


-------------------------
---- Workspace rules ----
-------------------------

hl.workspace_rule({ workspace = "w[tv1]s[false]", gaps_out = { top = 3, right = vars.singleWindowGapsOut, bottom = vars.singleWindowGapsOut, left = vars.singleWindowGapsOut } })
hl.workspace_rule({ workspace = "f[1]s[false]", gaps_out = { top = 3, right = vars.singleWindowGapsOut, bottom = vars.singleWindowGapsOut, left = vars.singleWindowGapsOut } })


---------------------
---- Layer rules ----
---------------------

hl.layer_rule({ match = { namespace = "hyprpicker" }, animation = "fade" })                 -- Colour picker out animation
hl.layer_rule({ match = { namespace = "selection" }, animation = "fade" })                  -- slurp
hl.layer_rule({ match = { namespace = "launcher" }, animation = "popin 80%", blur = true }) -- Fuzzel
