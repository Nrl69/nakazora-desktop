-- The settings file Hyprland is started with. Hyprland follows links in this path only once, at login, so it is a
-- small file that stays in place: each reload then reads the version that `current` points to at that moment.
local base = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")
dofile(base .. "/current/hypr/hyprland.lua")
