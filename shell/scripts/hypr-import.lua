-- Reads a Hyprland Lua file without applying it: every hl.* call is
-- replaced by a recorder, then the recorded settings are printed as JSON.
-- usage: lua5.4 hypr-import.lua <file.lua> [shortcuts.lua, printed as `shortcuts`]
local out = { options = {}, env = {}, curves = {}, animations = {}, monitors = {}, binds = {}, unbinds = {},
              windowRules = {}, layerRules = {}, workspaceRules = {}, autostart = {}, unsupported = {} }

local function flatten(t, prefix)
  for k, v in pairs(t) do
    local key = prefix and (prefix .. ":" .. k) or tostring(k):gsub("%.", ":")
    -- Hyprland's own spelling: general:col.active_border, input:touchpad:tap-to-click
    key = key:gsub(":col:", ":col."):gsub("tap_to_click", "tap-to-click")
    if type(v) == "table" and v.colors then
      out.options[key] = table.concat(v.colors, " ") .. " " .. (v.angle or 0) .. "deg"
    elseif type(v) == "table" and v.x then
      out.options[key] = { v.x, v.y }
    elseif type(v) == "table" and next(v) ~= nil and v[1] == nil then
      flatten(v, key)
    else
      out.options[key] = v
    end
  end
end

-- hl.dsp.a.b(args) -> { name = "a.b", args = {...} }
local function dsp(path)
  return setmetatable({}, {
    __index = function(_, k) return dsp(path and (path .. "." .. k) or k) end,
    __call = function(_, ...) return { __dsp = true, name = path, args = { ... } } end,
  })
end

hl = {
  dsp = dsp(nil),
  config = function(t) flatten(t, nil) end,
  env = function(k, v) table.insert(out.env, { name = k, value = tostring(v) }) end,
  curve = function(name, spec) table.insert(out.curves, { name = name, spec = spec }) end,
  animation = function(spec) table.insert(out.animations, spec) end,
  monitor = function(spec) table.insert(out.monitors, spec) end,
  bind = function(keys, d, flags)
    if type(d) == "table" and d.__dsp then
      table.insert(out.binds, { keys = keys, dispatcher = { name = d.name, args = d.args }, flags = flags or {} })
    else
      table.insert(out.unsupported, "bind " .. tostring(keys) .. " uses a Lua function")
    end
    return { unbind = function() end }
  end,
  unbind = function(keys) table.insert(out.unbinds, keys) end,
  window_rule = function(spec) table.insert(out.windowRules, spec); return { set_enabled = function() end } end,
  layer_rule = function(spec) table.insert(out.layerRules, spec); return { set_enabled = function() end } end,
  workspace_rule = function(spec) table.insert(out.workspaceRules, spec); return { set_enabled = function() end } end,
  exec_cmd = function(cmd) table.insert(out.autostart, { cmd = cmd, enabled = true }) end,
  on = function(ev, fn)
    if ev == "hyprland.start" then pcall(fn) else table.insert(out.unsupported, "event " .. ev) end
  end,
}
setmetatable(hl, { __index = function(_, k)
  return function() table.insert(out.unsupported, "hl." .. k) end
end })
require = function(m) table.insert(out.unsupported, "require " .. tostring(m)) end

local ok, err = pcall(dofile, arg[1])
if not ok then out.error = tostring(err) end
local found, shortcuts = pcall(dofile, arg[2] or "")
out.shortcuts = found and type(shortcuts) == "table" and shortcuts or nil

-- minimal JSON encoder
local function enc(v)
  local t = type(v)
  if t == "nil" then return "null"
  elseif t == "boolean" then return tostring(v)
  elseif t == "number" then return (v ~= v or v == math.huge or v == -math.huge) and "null" or string.format("%.14g", v)
  elseif t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      local m = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\t'] = '\\t', ['\r'] = '\\r' }
      return m[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
  elseif t == "table" then
    if v.__dsp then v.__dsp = nil end
    local n = #v
    local isArr = n > 0 or next(v) == nil
    if isArr then
      for k in pairs(v) do if type(k) ~= "number" then isArr = false break end end
    end
    local parts = {}
    if isArr then
      for i = 1, n do parts[#parts + 1] = enc(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local val = v[k]; if val == nil then val = v[tonumber(k)] end
      parts[#parts + 1] = enc(k) .. ":" .. enc(val)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return '"<' .. t .. '>"'
end
print(enc(out))
