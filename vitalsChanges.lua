-- rune-mm, Eljay's collection of Lua plugins for the Rune MUD client.
-- Copyright (C) 2026 eljay-mm
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <https://www.gnu.org/licenses/>.

-- Filename: eljayPlugins/vitalsChanges.lua
-- Purpose: Shows hp/sp/st losses and gains in the main window (GMCP-driven).
-- Version: 2.10
-- Date: 2026-Dec-28
--[[
TODO:
- insert planning notes here between revisions.
]]
-- Changelog:
--   2.10  2026-Dec-28  Header command rows now match help; helpstyle and settings
--        load on first use.
--   2.9  Removed the ignored name option from exact aliases.
--   2.8  Standardized command names, help, settings writes and header.
--   2.7  Added persistent debug state, exact bare command aliases, help and
--        load-time reporting.
--
-- How it works:
--   * Inspired by the MUSHclient plugin by Ruthgul.
--   * Listens for GMCP vitals packages and accepts several field aliases
--     for hp, sp and st.
--   * Compares complete updates with the previous values and prints changes.
--   * The first complete update establishes the baseline; disconnect resets it.
--   * Saves output, colour and debug settings in rune.store.
--
-- Commands (type without "/"):
--   vitals                      show this help
--   vitals on|off               enable or disable change output
--   vitals colour on|off        enable or disable ANSI colours
--   vitals color on|off         alias for colour on|off
--   vitals debug [on|off]       toggle or set raw GMCP debug
--   vitals check                show current values and settings
--   vitals                      short alias for vitalsChanges
--
-- Tweaks (top of file):
--   PACKAGES  GMCP packages checked for vitals
--   FIELDS    Field aliases accepted for hp, sp and st
--

local LOAD_STARTED = os.clock()

-- Command names: full command and short alias.
local NAME = "vitalsChanges"
local SHORT = "vitals"

local H

local function ensure_helpstyle()
  if not H then
    local ok, module = pcall(require, "helpstyle")
    H = (ok and type(module) == "table") and module or false
  end
end

local VERSION = "2.10"
local SETTINGS_KEY = "vitals.settings"

local PACKAGES = { "Char.Vitals", "Char.Status", "Char.Stats", "Char.Info" }

local FIELDS = {
  hp = { "hp", "hitpoints", "health" },
  sp = { "sp", "mana", "spellpoints", "mp" },
  st = { "st", "moves", "stamina", "mv", "endurance" },
}

local enabled = true
local use_color = true
local debug_enabled = false
local settings_loaded = false
local LOAD_MS = 0

local function load_settings()
  local ok, saved = pcall(rune.store.get, SETTINGS_KEY)
  if ok and type(saved) == "table" then
    if type(saved.enabled) == "boolean" then enabled = saved.enabled end
    if type(saved.color) == "boolean" then use_color = saved.color end
    if type(saved.debug) == "boolean" then debug_enabled = saved.debug end
  end
end

local function ensure_settings()
  if settings_loaded then return end
  settings_loaded = true
  load_settings()
end

local cur = { hp = nil, sp = nil, st = nil }
local seen_packages = {}
local resolved = {}

local function paint(color, text)
  local ok, styled = pcall(function()
    return rune.style[color](text)
  end)
  if ok and styled then return styled end
  return text
end

local function say(text)
  rune.echo(paint("cyan", "[" .. NAME .. "] ") .. tostring(text))
end

local function dbg(text)
  if debug_enabled then
    say("debug: " .. tostring(text))
  end
end

local function update_settings(mutate)
  local ok, fresh = pcall(rune.store.get, SETTINGS_KEY)
  if not ok or type(fresh) ~= "table" then fresh = {} end

  mutate(fresh)
  local saved_ok = pcall(rune.store.set, SETTINGS_KEY, fresh)
  if saved_ok then
    if type(fresh.enabled) == "boolean" then enabled = fresh.enabled end
    if type(fresh.color) == "boolean" then use_color = fresh.color end
    if type(fresh.debug) == "boolean" then debug_enabled = fresh.debug end
  end
end

local function fmt(label, num)
  local text = label .. " " .. (num > 0 and ("+" .. num) or tostring(num))
  if not use_color then return text end
  if num > 0 then return "\27[32m" .. text .. "\27[0m" end
  if num < 0 then return "\27[31m" .. text .. "\27[0m" end
  return text
end

local function pick(data, key)
  local cached = resolved[key]
  if cached then
    local value = tonumber(data[cached])
    if value ~= nil then return value end
  end

  for _, field in ipairs(FIELDS[key]) do
    local value = tonumber(data[field])
    if value ~= nil then
      resolved[key] = field
      return value
    end
  end

  return nil
end

local function describe(data)
  local parts = {}
  for key, value in pairs(data) do
    if type(value) ~= "table" and type(value) ~= "function" then
      parts[#parts + 1] = tostring(key) .. "=" .. tostring(value)
    end
  end
  table.sort(parts)
  return table.concat(parts, " ")
end

local function on_vitals(package)
  return function(data)
    if type(data) ~= "table" then
      dbg(package .. " (non-table): " .. tostring(data))
      return
    end

    if debug_enabled then
      dbg(package .. ": " .. describe(data))
    end

    local hp = pick(data, "hp")
    local sp = pick(data, "sp")
    local st = pick(data, "st")

    -- Only compare complete snapshots, avoiding mixed or partial updates.
    if hp == nil or sp == nil or st == nil then return end

    seen_packages[package] = true

    if cur.hp ~= nil and enabled then
      local dh, ds, dt = hp - cur.hp, sp - cur.sp, st - cur.st
      if dh ~= 0 or ds ~= 0 or dt ~= 0 then
        rune.echo(fmt("hp", dh) .. " " .. fmt("sp", ds) .. " " .. fmt("st", dt))
      end
    end

    cur.hp, cur.sp, cur.st = hp, sp, st
  end
end

local function status_line()
  return string.format(
    "v%s  enabled=%s colour=%s debug=%s  bindings=%d  load=%dms",
    VERSION,
    tostring(enabled),
    tostring(use_color),
    tostring(debug_enabled),
    #PACKAGES + 3,
    LOAD_MS
  )
end

local function show_help()
  ensure_helpstyle()
  ensure_settings()
  if not H then
    rune.echo(NAME .. "  (alias: " .. SHORT .. ")  - helpstyle unavailable")
    return
  end
  rune.echo(H.title(NAME .. "  (alias: " .. SHORT .. ")"))
  rune.echo(H.section("Commands"))
  rune.echo(H.line(SHORT, "show this help"))
  rune.echo(H.line(SHORT .. " on|off", "enable or disable change output"))
  rune.echo(H.line(SHORT .. " colour on|off", "enable or disable ANSI colours"))
  rune.echo(H.line(SHORT .. " color on|off", "alias for colour on|off"))
  rune.echo(H.line(SHORT .. " debug [on|off]", "toggle or set raw GMCP debug"))
  rune.echo(H.line(SHORT .. " check", "show current values and settings"))
  rune.echo(H.line(SHORT, "short alias for " .. NAME))
  rune.echo(H.foot(status_line()))
end

local function show_check()
  local packages = {}
  for package in pairs(seen_packages) do
    packages[#packages + 1] = package
  end
  table.sort(packages)

  say(string.format("hp=%s sp=%s st=%s",
    tostring(cur.hp), tostring(cur.sp), tostring(cur.st)))
  say(string.format("output=%s colour=%s debug=%s packages seen: %s",
    enabled and "on" or "off",
    use_color and "on" or "off",
    debug_enabled and "on" or "off",
    #packages > 0 and table.concat(packages, ", ") or "none yet"))
end

local function parse_toggle(word)
  if word == "on" then return true end
  if word == "off" then return false end
  return nil
end

local function run_command_impl(arg_text)
  ensure_settings()
  local words = {}
  for word in tostring(arg_text or ""):gmatch("%S+") do
    words[#words + 1] = word:lower()
  end

  local action = words[1] or ""

  if action == "on" or action == "off" then
    local value = action == "on"
    update_settings(function(saved) saved.enabled = value end)
    say("change output " .. action:upper())
  elseif action == "colour" or action == "color" then
    local value = parse_toggle(words[2])
    if value == nil then
      say("usage: " .. SHORT .. " colour on|off")
    else
      update_settings(function(saved) saved.color = value end)
      say("colour " .. (use_color and "ON" or "OFF"))
    end
  elseif action == "debug" then
    local value = parse_toggle(words[2])
    if value == nil then value = not debug_enabled end
    update_settings(function(saved) saved.debug = value end)
    say("debug " .. (debug_enabled and "ON" or "OFF"))
  elseif action == "check" then
    show_check()
  else
    show_help()
  end
end

local function run_command(arg_text)
  local ok, err = pcall(run_command_impl, arg_text)
  if not ok then say("error: " .. tostring(err)) end
end

-- Bare commands are aliases; rune.command.add would create slash commands.
rune.alias.exact(NAME, function(args, ctx)
  run_command(args)
end)

rune.alias.exact(SHORT, function(args, ctx)
  run_command(args)
end)

for _, package in ipairs(PACKAGES) do
  rune.gmcp.on(package, on_vitals(package))
end

rune.hooks.on("disconnected", function()
  cur.hp, cur.sp, cur.st = nil, nil, nil
end, { name = NAME .. "-disconnected" })

LOAD_MS = math.floor((os.clock() - LOAD_STARTED) * 1000 + 0.5)

say("v" .. VERSION .. " loaded (" .. NAME .. " or " .. SHORT .. " for help)")
