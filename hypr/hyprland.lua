-- Nakazora's Hyprland settings. This folder is replaced by every update: put your own lines in
-- ~/.config/nakazora/user.lua, which is loaded last and never touched.
--
-- Load order (later files win):
--   hyprland/*.lua                          the base
--   ~/.config/nakazora/shortcuts.lua        keys picked in Settings → Keybinds, for hyprland/keybinds.lua
--   ~/.config/nakazora/hyprland-gui.lua     written by the Settings window
--   ~/.config/nakazora/user.lua             your own lines

local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")
package.path = dir .. "/?.lua;" .. package.path
local conf = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/nakazora"

-- the shell reads the shortcuts from the first folder and writes its settings to the second
hl.env("NAKAZORA_HYPR", dir)
hl.env("NAKAZORA_CONFIG", conf)

-- every screen that the Settings window has no entry for
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

require("hyprland.env")
require("hyprland.general")
require("hyprland.input")
require("hyprland.misc")
require("hyprland.animations")
require("hyprland.decoration")
require("hyprland.group")
require("hyprland.rules")
require("hyprland.execs")
require("utils.shortcuts").load(conf .. "/shortcuts.lua")
require("hyprland.keybinds")

hl.animation({ leaf = "fadePopups", enabled = true, speed = 1, bezier = "default" })

-- a mistake in one of these two files must not take the rest of the desktop down: it is shown, then skipped
for _, name in ipairs({ "hyprland-gui.lua", "user.lua" }) do
    local file = io.open(conf .. "/" .. name)
    if file then
        file:close()
        local ok, err = pcall(dofile, conf .. "/" .. name)
        if not ok then
            hl.exec_cmd("notify-send -u critical -a Nakazora 'Mistake in " .. name .. "' '" .. tostring(err):gsub("'", "’") .. "'")
        end
    end
end
