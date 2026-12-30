-- Makes the shortcuts of hyprland/keybinds.lua. Each has a name, and exists once: with the keys picked in
-- Settings → Keybinds if there are any, else with its default ones. The picked keys are in shortcuts.lua next to
-- hyprland-gui.lua, which returns { ["Close the window"] = { "CTRL + Q" }, ... }; an empty list means no keys.
local M = {}

local picked = {}
local group = ""

-- everything made so far, in order; shell/scripts/hypr-binds.lua hands it to the Settings window
M.list = {}

local function problem(text)
    hl.exec_cmd("notify-send -u critical -a Nakazora 'Shortcuts' '" .. tostring(text):gsub("'", "’") .. "'")
end

function M.load(path)
    picked, group, M.list = {}, "", {}
    local file = io.open(path)
    if not file then return end
    file:close()
    local ok, result = pcall(dofile, path)
    if ok and type(result) == "table" then
        picked = result
    else
        problem("shortcuts.lua can't be read, so every shortcut has its default keys. " .. (ok and "" or tostring(result)))
    end
end

-- the heading for the next shortcuts in Settings
function M.group(name) group = name end

-- a lone modifier ("SUPER + SUPER_L") only counts as pressed once it is let go without another key
local function lone_modifier(key)
    return key:match("^super_[lr]$") or key:match("^control_[lr]$") or key:match("^alt_[lr]$") or key:match("^shift_[lr]$")
end

local function make(keys, name, action, flags)
    local key = keys:match("([^+%s]+)%s*$")
    key = key and key:lower() or ""
    local options = { description = name }
    for flag, value in pairs(flags or {}) do
        -- scrolling is never key-repeated
        if not (flag == "repeating" and key:find("mouse", 1, true)) then options[flag] = value end
    end
    if lone_modifier(key) then options.release = true end
    hl.bind(keys, action, options)
end

-- KEYS: one shortcut or a list of them. NAME: shown in Settings, and what picked keys are saved under, so renaming
-- one gives it its default keys again. FLAGS: options of hl.bind. SET: name of a row in Settings that stands for
-- several shortcuts with the same modifiers, like the ten workspaces.
function M.bind(keys, name, action, flags, set)
    if type(keys) == "string" then keys = { keys } end
    local mine = type(picked[name]) == "table" and picked[name] or nil
    M.list[#M.list + 1] = { name = name, group = group, set = set, default = keys, keys = mine or keys,
                            device = flags and flags.device }
    if not mine then
        for _, combo in ipairs(keys) do make(combo, name, action, flags) end
        return
    end
    for _, combo in ipairs(mine) do
        local ok, err = pcall(make, tostring(combo), name, action, flags)
        if not ok then problem(name .. ": " .. tostring(combo) .. " doesn't work. " .. tostring(err)) end
    end
end

return M
