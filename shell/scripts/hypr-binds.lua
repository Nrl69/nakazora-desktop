-- Lists every shortcut a Hyprland Lua config defines, WITHOUT applying anything: the config runs
-- against a recording stand-in for `hl`, with shell commands and file writes disabled.
-- Prints { binds, unbinds, errors, shortcuts } as JSON. `shortcuts` are the ones with a name that Settings can give
-- other keys (hypr/utils/shortcuts.lua); their binds have `named` set.
-- usage: lua5.4 hypr-binds.lua <entry hyprland.lua> [file to skip, e.g. the generated settings file]
local entry, skip = arg[1], arg[2]
local dir = entry:match("^(.*)/[^/]*$") or "."
local out = { binds = {}, unbinds = {}, errors = {} }
local submap = ""

-- no side effects from user code
os.execute = function() return nil end
io.popen = function() return nil end
os.remove = function() return nil end
os.rename = function() return nil end
local real_open = io.open
io.open = function(path, mode)
  if mode and mode:match("[wa+]") then return nil, "disabled" end
  return real_open(path, mode)
end

-- a value that tolerates anything: indexing, calling, method calls
local stub
stub = setmetatable({}, {
  __index = function() return stub end,
  __call = function() return stub end,
  __tostring = function() return "" end,
  __concat = function(a, b) return tostring(a == stub and "" or a) .. tostring(b == stub and "" or b) end,
})

local function dsp(path)
  return setmetatable({}, {
    __index = function(_, k) return dsp(path and (path .. "." .. k) or k) end,
    __call = function(_, ...) return { __dsp = true, name = path, args = { ... } } end,
  })
end

local function src()
  local info = debug.getinfo(3, "Sl")
  return info and ((info.short_src or "?"):gsub("^.*/", "") .. ":" .. (info.currentline or 0)) or "?",
         info and info.source:match("^@(.*)")
end

hl = setmetatable({
  dsp = dsp(nil),
  version = function() return "0.56.2" end,
  bind = function(keys, d, opts)
    local source, file = src()
    local rec = { keys = tostring(keys), handler = "function", flags = {}, submap = submap, source = source, file = file }
    rec.named = rec.source:match("^shortcuts%.lua:") ~= nil or nil
    if type(d) == "table" and d.__dsp then
      rec.handler = "dispatcher"
      rec.dispatcher = { name = d.name, args = d.args }
    end
    if type(opts) == "table" then
      for k, v in pairs(opts) do
        if type(v) ~= "function" and type(v) ~= "userdata" then rec.flags[k] = v end
      end
    end
    table.insert(out.binds, rec)
    return setmetatable({}, { __index = function() return function() return true end end })
  end,
  unbind = function(keys) table.insert(out.unbinds, { keys = tostring(keys), source = (src()) }) end,
  define_submap = function(name, a, b)
    local prev = submap
    submap = tostring(name)
    local fn = type(a) == "function" and a or b
    if type(fn) == "function" then
      local ok, err = pcall(fn)
      if not ok then table.insert(out.errors, "submap " .. submap .. ": " .. tostring(err)) end
    end
    submap = prev
  end,
  -- the other events are about a window, which there is none of here
  on = function(event, fn)
    if type(fn) == "function" and event:find("^hyprland%.start") then
      local ok, err = pcall(fn)
      if not ok then table.insert(out.errors, "hl.on: " .. tostring(err)) end
    end
    return stub
  end,
}, { __index = function() return stub end })

-- require/dofile resolve next to the entry file, like Hyprland does
local loaded = {}
require = function(mod)
  if loaded[mod] ~= nil then return loaded[mod] end
  local rel = tostring(mod):gsub("%.", "/")
  local cands = { dir .. "/" .. rel .. ".lua", dir .. "/" .. rel .. "/init.lua" }
  -- then the config's own package.path additions
  local found = package.searchpath(tostring(mod), package.path)
  if found then cands[#cands + 1] = found end
  for _, cand in ipairs(cands) do
    local f = real_open(cand, "r")
    if f then
      f:close()
      if skip and cand == skip then loaded[mod] = true; return true end
      local chunk, err = loadfile(cand)
      if not chunk then error(err, 2) end
      local ok, res = pcall(chunk)
      if not ok then error(res, 2) end
      loaded[mod] = res == nil and true or res
      return loaded[mod]
    end
  end
  error("module '" .. tostring(mod) .. "' not found", 2)
end
local real_dofile = dofile
dofile = function(path)
  if path and not path:match("^/") then path = dir .. "/" .. path end
  if skip and path == skip then return nil end
  return real_dofile(path)
end

local ok, err = pcall(dofile, entry)
if not ok then table.insert(out.errors, tostring(err)) end
local shortcuts = loaded["utils.shortcuts"]
out.shortcuts = type(shortcuts) == "table" and shortcuts.list or {}

-- JSON (same encoder as hypr-import.lua)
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
    if v == stub then return "null" end
    v.__dsp = nil
    local n = #v
    local isArr = n > 0 or next(v) == nil
    if isArr then for k in pairs(v) do if type(k) ~= "number" then isArr = false break end end end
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
  return "null"
end
print(enc(out))
