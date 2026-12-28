-- Smoke tests for the rune-mm plugins.
--
-- Run from the repository root with Lua 5.1:
--   lua5.1 tools/testPlugins.lua
--
-- Every plugin loads with a stub of the Rune API and stub helpstyle/charname
-- modules. Each plugin must load without error, print a load line, register its
-- full command and short alias, show help for both, and handle the on/off and
-- debug toggles. Both a logged-in and a pre-login character are tested. No
-- alias may be registered by two plugin files. Every regex alias pattern must
-- show its alias words, and a plugin that also has a regex alias for its
-- command word must run it without error.

local ROOT = (arg and arg[0] or "tools/testPlugins.lua"):match("^(.*)[/\\]tools[/\\][^/\\]+$") or "."

-- Collect the .lua files in the repository root.
local function root_lua_files()
  local cmd
  if package.config:sub(1, 1) == "\\" then
    cmd = 'dir /b /A-D "*.lua"'
  else
    cmd = 'ls -1 *.lua'
  end
  local p = assert(io.popen(cmd))
  local files = {}
  for line in p:lines() do
    line = line:gsub("%s+$", "")
    if line ~= "" then files[#files + 1] = line end
  end
  p:close()
  table.sort(files)
  return files
end

local function deep_copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = deep_copy(x) end
  return t
end

local function deep_equal(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not deep_equal(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

-- Each test gets a fresh stub environment, so plugins cannot affect each other.
local current -- stub modules read the current environment

local function new_env(name)
  local env = {
    name = name,
    charname = name,
    echo = {},
    sent = {},
    exact = {},
    regex = {},
    store = {},
    store_writes = 0,
    timers = {},
    hooks = {},
    callbacks = {},
  }

  local style = setmetatable({
    cyan = function(t) return t end,
  }, {
    __index = function() return function(t) return t end end,
    __call = function(_, t) return t end,
  })

  local alias = {}
  function alias.exact(cmd, handler)
    env.exact[cmd] = handler
    return true
  end
  function alias.regex(pattern, handler, opts)
    env.regex[#env.regex + 1] = { pattern = pattern, handler = handler, opts = opts }
    return true
  end

  local trigger = {}
  function trigger.regex(pattern, handler, opts)
    env.regex[#env.regex + 1] = { pattern = pattern, handler = handler, opts = opts, trigger = true }
    return (type(opts) == "table" and opts.name) or true
  end
  function trigger.contains(text, handler, opts)
    env.regex[#env.regex + 1] = { pattern = text, handler = handler, opts = opts, trigger = true }
    return (type(opts) == "table" and opts.name) or true
  end
  function trigger.remove() return true end

  local store = {}
  function store.get(key)
    return deep_copy(env.store[key])
  end
  function store.set(key, value)
    env.store_writes = env.store_writes + 1
    env.store[key] = deep_copy(value)
    return true
  end

  local function make_handle(id)
    return {
      id = id,
      disable = function(self) if env.enabled_handles then env.enabled_handles[self] = false end; return true end,
      enable = function(self) if env.enabled_handles then env.enabled_handles[self] = true end; return true end,
      remove = function() return true end,
      cancel = function() return true end,
    }
  end
  env.enabled_handles = setmetatable({}, { __mode = "k" })

  local hooks = {}
  function hooks.on(event, fn, opts)
    env.hooks[event] = fn
    local h = make_handle((type(opts) == "table" and opts.name) or event)
    env.enabled_handles[h] = true
    return h
  end
  function hooks.disable() return true end
  function hooks.remove() return true end

  local timer = {}
  local next_timer = 0
  function timer.after(sec, fn, opts)
    next_timer = next_timer + 1
    env.timers[next_timer] = { kind = "after", sec = sec, fn = fn, opts = opts }
    return make_handle((type(opts) == "table" and opts.name) or next_timer)
  end
  function timer.every(sec, fn, opts)
    next_timer = next_timer + 1
    env.timers[next_timer] = { kind = "every", sec = sec, fn = fn, opts = opts }
    return make_handle((type(opts) == "table" and opts.name) or next_timer)
  end
  function timer.remove() return true end

  local gmcp = {}
  function gmcp.on() return true end
  function gmcp.subscribe() return true end
  function gmcp.send() return true end
  function gmcp.get() return nil end
  function gmcp.is_enabled() return true end

  local log = {}
  env.log_active = nil
  function log.status() return env.log_active end
  function log.start(target)
    env.log_active = target or "stub.log"
    return env.log_active
  end
  function log.stop()
    env.log_active = nil
    return true
  end
  function log.write() return true end

  local session = {}
  function session.get(key) return env.store["session:" .. key] end
  function session.set(key, value)
    env.store["session:" .. key] = value
    return true
  end
  function session.delete(key)
    env.store["session:" .. key] = nil
    return true
  end

  local group = {}
  function group.enable() return true end
  function group.disable() return true end
  function group.is_enabled() return true end

  local clipboard = {}
  function clipboard.set() return true end
  function clipboard.get() return "" end

  local pane = {}
  function pane.is_hidden() return false end
  function pane.replace() return true end
  function pane.show() return true end

  local ui = { layout = function() return true end, picker = {} }
  function ui.picker.show() return nil end

  env.rune = {
    alias = alias,
    trigger = trigger,
    store = store,
    hooks = hooks,
    timer = timer,
    gmcp = gmcp,
    log = log,
    session = session,
    group = group,
    clipboard = clipboard,
    pane = pane,
    ui = ui,
    style = style,
    config = { set = function() return true end },
    command = { add = function() return true end },
    bind = function() return true end,
    send = function(cmd) env.sent[#env.sent + 1] = tostring(cmd) end,
    echo = function(msg) env.echo[#env.echo + 1] = tostring(msg) end,
    execute = function() return true end,
    exec = function() return true end,
    config_dir = env.tmpdir or ("/tmp/rune-mm-smoke-" .. tostring(os.time())),
  }

  local helpstyle = {}
  function helpstyle.title(s) return "== " .. tostring(s) .. " ==" end
  function helpstyle.section(s) return "-- " .. tostring(s) .. " --" end
  function helpstyle.line(a, b) return "  " .. tostring(a) .. "  " .. tostring(b) end
  function helpstyle.foot(s) return "  " .. tostring(s) end

  local charname = {}
  function charname.get() return env.charname end
  function charname.key(prefix) return prefix .. "." .. tostring(env.charname or "") end
  function charname.on_change(cb)
    env.charname_callbacks = env.charname_callbacks or {}
    env.charname_callbacks[#env.charname_callbacks + 1] = cb
  end

  env.mods = { helpstyle = helpstyle, charname = charname }
  env.rune.alias.regex = alias.regex
  return env
end

-- Searcher for require("eljayPlugins/<name>") that maps to the repository root.
table.insert(package.loaders, 1, function(name)
  local base = name:match("^eljayPlugins/(.+)$")
  if base then
    local chunk, err = loadfile(ROOT .. "/" .. base .. ".lua")
    if not chunk then return "\n\t" .. tostring(err) end
    return chunk
  end
end)

local function fresh_require(name)
  package.loaded[name] = nil
  return require(name)
end

local function load_plugin(env, modname)
  current = env
  package.loaded["helpstyle"] = nil
  package.loaded["charname"] = nil
  package.loaded[modname] = nil
  package.preload["helpstyle"] = function() return current.mods.helpstyle end
  package.preload["charname"] = function() return current.mods.charname end
  rune = env.rune
  return fresh_require(modname)
end

local failures = {}
local checks = 0

local function check(cond, msg)
  checks = checks + 1
  if not cond then
    failures[#failures + 1] = msg
    io.write("FAIL: " .. msg .. "\n")
  end
end

local function printed_since(env, before)
  local printed = 0
  for i = before + 1, #env.echo do
    if env.echo[i] ~= "" then printed = printed + 1 end
  end
  return printed
end

-- Regex aliases whose pattern names this command word.
local function regex_aliases_named(env, cmd)
  local found = {}
  for _, entry in ipairs(env.regex) do
    if not entry.trigger and type(entry.pattern) == "string"
      and entry.pattern:find(cmd, 1, true) then
      found[#found + 1] = entry
    end
  end
  return found
end

-- Find regex aliases for a command; if none name the command, try them all.
local function regex_aliases_for(env, cmd)
  local found = regex_aliases_named(env, cmd)
  if #found > 0 then return found end
  local all = {}
  for _, entry in ipairs(env.regex) do
    if not entry.trigger and type(entry.pattern) == "string" then
      all[#all + 1] = entry
    end
  end
  return all
end

-- Call a regex alias handler with the match shapes used by the plugins:
-- full args in capture 1 and 2, or first word plus rest.
local function run_regex_handler(env, cmd, args)
  local entries = regex_aliases_for(env, cmd)
  if #entries == 0 then
    return false, "neither exact alias nor regex alias for '" .. tostring(cmd) .. "' is registered"
  end
  local first, rest = args:match("^(%S*)%s*(.-)$")
  local candidates = {
    function() return { args, args } end,
    function() return { first, rest } end,
    function() return { " " .. args, args } end,
    function() return nil end,
  }
  local last_err, fallback_printed
  for _, entry in ipairs(entries) do
    for _, make in ipairs(candidates) do
      local matches = make()
      local before, writes = #env.echo, env.store_writes
      local ok, err = pcall(entry.handler, matches, { line = cmd .. (args ~= "" and (" " .. args) or ""), matches = matches })
      if ok then
        local printed = printed_since(env, before)
        if printed > 0 or env.store_writes > writes then
          return true, printed
        end
        if fallback_printed == nil then fallback_printed = printed end
      else
        last_err = err
      end
    end
  end
  if fallback_printed ~= nil then return true, fallback_printed end
  return false, "regex alias for '" .. tostring(cmd) .. "' args '" .. tostring(args)
    .. "' failed" .. (last_err and (": " .. tostring(last_err)) or "")
end

local function run_exact_handler(env, cmd, args)
  local handler = env.exact[cmd]
  if not handler then
    return false, "alias '" .. tostring(cmd) .. "' is not registered"
  end
  -- Some plugins register an alias as a redirect string ("jms" -> "jmcSolver solve").
  if type(handler) == "string" then
    local redirect_cmd, redirect_args = handler:match("^(%S+)%s*(.*)$")
    return run_handler(env, redirect_cmd, (redirect_args or "") .. (args ~= "" and (" " .. args) or ""))
  end
  local before = #env.echo
  local ok, err = pcall(handler, args or "", {})
  if not ok then
    return false, "alias '" .. tostring(cmd) .. "' args '" .. tostring(args) .. "' raised: " .. tostring(err)
  end
  return true, printed_since(env, before)
end

-- Run a command. As in Rune, exact aliases are checked first; the regex alias
-- is used only when the command has no exact alias.
local function run_handler(env, cmd, args)
  args = args or ""
  if env.exact[cmd] ~= nil then
    return run_exact_handler(env, cmd, args)
  end
  return run_regex_handler(env, cmd, args)
end

-- Literal alias words at the start of a regex alias pattern: the top-level
-- group right after "^". Handles "^(word|word)...", "^(?:word|word)...",
-- and optional suffixes such as "^(goto(?:Aliases)?...".
local function pattern_alias_keys(pattern)
  if pattern:sub(1, 2) ~= "^(" then return {} end

  -- Find the matching ")" of the first group, skipping nested groups.
  local depth, close = 0, nil
  for i = 2, #pattern do
    local c = pattern:sub(i, i)
    if c == "(" then
      depth = depth + 1
    elseif c == ")" then
      depth = depth - 1
      if depth == 0 then close = i break end
    end
  end
  if not close then return {} end

  local inner = pattern:sub(3, close - 1):gsub("^%?:", "")
  local keys = {}
  if inner:find("(", 1, true) then
    -- Optional literal suffixes, such as "goto(?:Aliases)?".
    local word = inner:match("^([%w_%-]+)") or ""
    if word ~= "" then keys[1] = word end
    for suffix in inner:gmatch("%(%?:([%w_%-]+)%)%?") do
      word = word .. suffix
      keys[#keys + 1] = word
    end
    return keys
  end
  for alt in (inner .. "|"):gmatch("(.-)|") do
    if alt:match("^[%w_%-]+$") then keys[#keys + 1] = alt end
  end
  return keys
end

local alias_owner = {}

local function check_duplicate_aliases(file, env)
  local seen, dups = {}, {}   -- other file -> shared keys
  local function add(key)
    if seen[key] then return end
    seen[key] = true
    local owner = alias_owner[key]
    if owner == nil then
      alias_owner[key] = file
    elseif owner ~= file then
      local list = dups[owner]
      if not list then list = {} dups[owner] = list end
      list[#list + 1] = key
    end
  end
  for cmd in pairs(env.exact) do add(cmd) end
  for _, entry in ipairs(env.regex) do
    if not entry.trigger then
      local keys = pattern_alias_keys(entry.pattern)
      check(#keys > 0, file .. ": no alias words found in regex pattern: "
        .. tostring(entry.pattern))
      for _, key in ipairs(keys) do add(key) end
    end
  end

  local owners = {}
  for owner in pairs(dups) do owners[#owners + 1] = owner end
  table.sort(owners)
  for _, owner in ipairs(owners) do
    local keys = dups[owner]
    table.sort(keys)
    local quoted = {}
    for i, key in ipairs(keys) do quoted[i] = "'" .. key .. "'" end
    local one = #keys == 1
    check(false, (one and "alias " or "aliases ") .. table.concat(quoted, ", ")
      .. (one and " is" or " are") .. " registered by both "
      .. owner .. " and " .. file)
  end
end

local function read_names(file)
  local f = assert(io.open(ROOT .. "/" .. file, "r"))
  local src = f:read("*a")
  f:close()
  local name = src:match('local%s+NAME%s*=%s*"([^"]+)"')
  local short = src:match('local%s+SHORT%s*=%s*"([^"]+)"')
  return name, short
end

local files = root_lua_files()
check(#files > 0, "no .lua files found in " .. ROOT)

for _, file in ipairs(files) do
  local base = file:gsub("%.lua$", "")
  local is_loader = base == "initEljay" or base == "initEljay-splitScreen"

  if base == "personal" then
    -- Config template: loads as a module table, not as a plugin.
    local env = new_env(nil)
    current = env
    package.loaded["helpstyle"] = nil
    package.loaded["charname"] = nil
    package.loaded["eljayPlugins/personal"] = nil
    rune = env.rune
    local chunk, lerr = loadfile(ROOT .. "/" .. file)
    check(chunk ~= nil, file .. ": cannot compile: " .. tostring(lerr))
    if chunk then
      local ok, result = pcall(chunk)
      check(ok, file .. " raised on load: " .. tostring(result))
      check(ok and type(result) == "table", file .. " did not return a config table")
      check(ok and type(result) == "table" and type(result.after) == "function",
        file .. " has no after function")
    end
  elseif is_loader then
    local env = new_env("tester")
    local modname = "eljayPlugins/" .. base
    local ok, err = pcall(load_plugin, env, modname)
    check(ok, file .. " raised on load: " .. tostring(err))
    if ok then
      local text = table.concat(env.echo, "\n")
      local loaded, total = text:match("loaded (%d+)/(%d+) plugins")
      check(loaded ~= nil, file .. ": no load summary line")
      check(loaded == total and tonumber(total) > 0,
        file .. ": loaded " .. tostring(loaded) .. "/" .. tostring(total) .. " plugins")
      check(not text:find("failed to load"), file .. ": one or more plugins failed to load")
    end
  else
    local name, short = read_names(file)
    check(name == base, file .. ': NAME is "' .. tostring(name) .. '", expected "' .. base .. '"')
    check(type(short) == "string" and short ~= "",
      file .. ": no SHORT local found in source")

    for _, charname in ipairs({ "tester", false }) do
      local mode = charname and "logged-in" or "pre-login"
      local env = new_env(charname or nil)
      local modname = "eljayPlugins/" .. base
      local ok, err = pcall(load_plugin, env, modname)
      check(ok, file .. " (" .. mode .. ") raised on load: " .. tostring(err))

      if ok then
        if charname then
          check_duplicate_aliases(file, env)
          -- Simulate charname.lua reporting the name for the first time.
          for _, cb in ipairs(env.charname_callbacks or {}) do
            pcall(cb, nil, "tester")
          end
        end
        -- characterLog prints its log path row on the first timer tick, so
        -- run pending timers once when a plugin printed nothing at load.
        if charname and #env.echo == 0 then
          for _, t in ipairs(env.timers) do pcall(t.fn) end
        end
        if charname then
          check(#env.echo > 0, file .. " (logged-in) printed no load line")
        end

        if name then
          local help_before = #env.echo
          local hok, hres = run_handler(env, name, "")
          check(hok, file .. " (" .. mode .. "): " .. tostring(hres))
          check(hok and hres > 0, file .. " (" .. mode .. "): bare '" .. name .. "' printed no help")
          for i = help_before + 1, #env.echo - 1 do
            check(#env.echo[i] <= 76,
              file .. " (" .. mode .. "): help line longer than 76 chars: " .. env.echo[i])
          end
        end

        if short then
          local help_before = #env.echo
          local hok, hres = run_handler(env, short, "")
          check(hok, file .. " (" .. mode .. "): " .. tostring(hres))
          check(hok and hres > 0, file .. " (" .. mode .. "): bare '" .. short .. "' printed no help")
          for i = help_before + 1, #env.echo - 1 do
            check(#env.echo[i] <= 76,
              file .. " (" .. mode .. "): help line longer than 76 chars: " .. env.echo[i])
          end
        end

        if charname and short then
          -- Toggles must run without error and save something before the
          -- command finishes.
          local writes_before = env.store_writes
          local tok, tres = run_handler(env, short, "off")
          check(tok, file .. ": '" .. short .. " off' failed: " .. tostring(tres))
          tok, tres = run_handler(env, short, "on")
          check(tok, file .. ": '" .. short .. " on' failed: " .. tostring(tres))
          tok, tres = run_handler(env, short, "debug on")
          check(tok, file .. ": '" .. short .. " debug on' failed: " .. tostring(tres))
          tok, tres = run_handler(env, short, "debug off")
          check(tok, file .. ": '" .. short .. " debug off' failed: " .. tostring(tres))
          check(env.store_writes > writes_before,
            file .. ": on/off and debug toggles saved nothing to rune.store")
        end

        if charname then
          -- Command parsing: every registered alias must accept empty and
          -- sample arguments without raising an error.
          for cmd, handler in pairs(env.exact) do
            if type(handler) ~= "string" then
              local ok1, err1 = pcall(handler, "", {})
              check(ok1, file .. ": exact alias '" .. cmd .. "' raised on empty args: " .. tostring(err1))
              local ok2, err2 = pcall(handler, "test", {})
              check(ok2, file .. ": exact alias '" .. cmd .. "' raised on 'test' args: " .. tostring(err2))
            end
          end
          for _, entry in ipairs(env.regex) do
            if not entry.trigger then
              local okr, errr = pcall(entry.handler, { "test", "" }, { line = "test" })
              check(okr, file .. ": regex alias raised on sample args: "
                .. tostring(entry.pattern) .. ": " .. tostring(errr))
            end
          end

          -- Settings persistence: reload with the same store and confirm the
          -- saved enabled/debug values survive and the plugin still loads.
          local saved_store = deep_copy(env.store)
          local hcmd = name or short
          local footer_before
          if hcmd then
            rune = env.rune
            run_handler(env, hcmd, "")
            footer_before = env.echo[#env.echo]
          end
          local env2 = new_env(charname)
          env2.store = deep_copy(saved_store)
          local rok, rerr = pcall(load_plugin, env2, modname)
          -- Simulate charname.lua reporting the name, as on first load.
          if rok then
            for _, cb in ipairs(env2.charname_callbacks or {}) do
              pcall(cb, nil, charname)
            end
          end
          current = env
          rune = env.rune
          check(rok, file .. ": reload with saved store raised: " .. tostring(rerr))
          if rok then
            check(deep_equal(env2.store, saved_store),
              file .. ": store changed on reload with saved settings")
            if hcmd then
              rune = env2.rune
              local hok, hres = run_handler(env2, hcmd, "")
              rune = env.rune
              check(hok, file .. ": help after reload failed: " .. tostring(hres))
              local footer_after = env2.echo[#env2.echo]
              local eb, db = (footer_before or ""):match("enabled=(%S+)"), (footer_before or ""):match("debug=(%S+)")
              local ea, da = (footer_after or ""):match("enabled=(%S+)"), (footer_after or ""):match("debug=(%S+)")
              if eb or db then
                check(eb == ea, file .. ": restored enabled mismatch after reload")
                check(db == da, file .. ": restored debug mismatch after reload (" .. tostring(db) .. " vs " .. tostring(da) .. ")")
              end
            end

            -- Settings migration: reload with an older-shaped store and
            -- confirm the plugin still loads and shows help.
            local legacy_store = deep_copy(saved_store)
            for key, value in pairs(legacy_store) do
              if type(value) == "table" then
                value.version = 0
                if value.enabled ~= nil then value.enabled = "yes" end
                if value.debug ~= nil then value.debug = 1 end
                if value.offset ~= nil then value.offset = "bad" end
                if value.on ~= nil then value.on = "yes" end
              end
            end
            local env3 = new_env(charname)
            env3.store = deep_copy(legacy_store)
            local mok, merr = pcall(load_plugin, env3, modname)
            if mok then
              for _, cb in ipairs(env3.charname_callbacks or {}) do
                pcall(cb, nil, charname)
              end
            end
            current = env
            rune = env.rune
            check(mok, file .. ": reload with legacy settings raised: " .. tostring(merr))
            if mok and hcmd then
              rune = env3.rune
              local mhok, mhres = run_handler(env3, hcmd, "")
              rune = env.rune
              check(mhok, file .. ": help after legacy reload failed: " .. tostring(mhres))
            end
          end
        end

        if charname then
          -- A plugin that also has a regex alias naming its command word
          -- must handle that path too (fallback for Rune before v0.13.0).
          for _, cmd in ipairs({ name or "", short or "" }) do
            if cmd ~= "" and env.exact[cmd] ~= nil
              and #regex_aliases_named(env, cmd) > 0 then
              local rok, rres = run_regex_handler(env, cmd, "")
              check(rok and rres > 0, file .. ": regex alias for '" .. cmd
                .. "' failed: " .. tostring(rres))
            end
          end
        end
      end
    end
  end
end

io.write(string.format("Ran %d checks across %d files\n", checks, #files))
if #failures > 0 then
  io.write(string.format("%d check(s) failed\n", #failures))
  os.exit(1)
end
io.write("OK\n")
