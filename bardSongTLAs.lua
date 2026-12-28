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

-- Filename: eljayPlugins/bardSongTLAs.lua
-- Purpose: Provide three-letter aliases for bard songs.
-- Version: 2.13
-- Date: 2026-Dec-28
--[[
TODO:
- insert planning notes here between revisions.
]]
-- Changelog:
--   2.13  2026-Dec-28  Header command title standardised.
--   2.12  Each song row now stores its group title, replacing index
--        ranges for list output; the shared song alias is named bard-song-tla;
--        header rows match help; helpstyle and settings wait for first use.
--   2.11  list [text] filters by TLA or song name, ignoring case.
--   2.10  Standardized command names, settings writes, and help output.
--   2.9  Removed the Song aliases section from help.
--   2.8  Moved the short alias after the debug command in help; removed redundant list-help wording.
--   2.7  Standardized command help, footer, alias documentation, and registered-binding count.
--   2.6  Added a list subcommand to show all configured TLAs and their songs.
--   2.5  Standardized header, help, persistent toggles, command aliases, and load-time reporting.
--   2.4  Cyan prefix and loader line; all song TLAs share a single alias; commands use one regex.
--   2.3  Renamed command to bardSongTLAs with short alias bard; help lists all TLAs.
--   2.2  Added command summary, enable/disable toggle, debug toggle, and persistent settings.
--
-- How it works:
--   * Each row maps a TLA to a bard song, e.g. "bfi" -> play 'fireball'.
--   * Songs are grouped as in 'help music': Peace, Martial, and Versatile.
--   * One alias matches all TLAs; add a song by adding a row with its group.
--   * The list subcommand shows songs by type, filtered by TLA or song name.
--   * Only curated song names are sent; user-supplied text is not forwarded.
--   * When disabled, song aliases do nothing; settings persist in rune.store.
--
-- Commands (type without "/"):
--   bardSongTLAs                  show this help
--   bard list [text]              list songs; optionally filter
--   bard on|off                   enable or disable song aliases
--   bard debug on|off             enable or disable debug messages
--   bard                          short alias for bardSongTLAs
--
-- Tweaks (top of file):
--   * songs  TLA, song name and group mappings
--

local LOAD_STARTED = os.clock()

-- Command names: full command and short alias.
local NAME = "bardSongTLAs"
local SHORT = "bard"

local VERSION = "2.13"
local SETTINGS_KEY = "bardSongTLAs.settings"

local enabled = true
local debug_enabled = false
local settings_loaded = false
local load_ms = 0

local H

local function prefix()
  local text = "[" .. NAME .. "] "
  if rune.style and type(rune.style.cyan) == "function" then
    local ok, colored = pcall(rune.style.cyan, text)
    if ok and type(colored) == "string" then
      return colored
    end
  end
  return text
end

local function styled_tla(tla)
  if rune.style and type(rune.style.cyan) == "function" then
    local ok, colored = pcall(rune.style.cyan, tla)
    if ok and type(colored) == "string" then
      return colored
    end
  end
  return tla
end

local function say(text)
  rune.echo(prefix() .. text)
end

local function dbg(fmt, ...)
  if not debug_enabled then
    return
  end

  local ok, message = pcall(string.format, fmt, ...)
  say("debug: " .. (ok and message or tostring(fmt)))
end

local function load_settings()
  if not (rune.store and type(rune.store.get) == "function") then
    return
  end

  local ok, stored = pcall(rune.store.get, SETTINGS_KEY)
  if ok and type(stored) == "table" then
    if type(stored.enabled) == "boolean" then
      enabled = stored.enabled
    end
    if type(stored.debug) == "boolean" then
      debug_enabled = stored.debug
    end
  end
end

local function ensure_settings()
  if not settings_loaded then
    settings_loaded = true
    load_settings()
  end
end

local function update_settings(mutate)
  local fresh = {}
  if rune.store and type(rune.store.get) == "function" then
    local ok, stored = pcall(rune.store.get, SETTINGS_KEY)
    if ok and type(stored) == "table" then
      fresh = stored
    end
  end

  mutate(fresh)

  if rune.store and type(rune.store.set) == "function" then
    pcall(rune.store.set, SETTINGS_KEY, fresh)
  end

  if type(fresh.enabled) == "boolean" then
    enabled = fresh.enabled
  end
  if type(fresh.debug) == "boolean" then
    debug_enabled = fresh.debug
  end
end

local function bool_text(value)
  return value and "true" or "false"
end

local GROUP_TITLES = { "Peace songs", "Martial songs", "Versatile songs" }

local songs = {
  -- Peace songs (not in combat)
  { "bbm", "battle march", "Peace songs" },
  { "bdi", "detect invisibility", "Peace songs" },
  { "bfl", "footloose", "Peace songs" },
  { "bes", "enhanced strength", "Peace songs" },
  { "bep", "epiphany", "Peace songs" },
  { "bih", "inspirational hymn", "Peace songs" },
  { "ble", "levitation", "Peace songs" },
  { "bli", "light", "Peace songs" },
  { "bml", "mass levitation", "Peace songs" },
  { "bsh", "shield", "Peace songs" },
  { "bts", "traveling song", "Peace songs" },

  -- Martial songs (in combat)
  { "bbl", "blindness", "Martial songs" },
  { "bcy", "cacophony", "Martial songs" },
  { "bfi", "fireball", "Martial songs" },
  { "bea", "earworm", "Martial songs" },
  { "bhw", "hands of wind", "Martial songs" },
  { "bha", "harmonize", "Martial songs" },
  { "bsl", "hinder", "Martial songs" },
  { "bpd", "pensive dirge", "Martial songs" },
  { "bpf", "plodding fugue", "Martial songs" },
  { "bsn", "soothing nocturne", "Martial songs" },
  { "bto", "tremolo", "Martial songs" },
  { "bom", "ode to the moon", "Martial songs" },
  { "bte", "tempus rigor", "Martial songs" },

  -- Versatile songs (any time)
  { "bca", "calm", "Versatile songs" },
  { "bcl", "cure light", "Versatile songs" },
  { "bip", "invigorating performance", "Versatile songs" },
  { "bnf", "nights fortune", "Versatile songs" },
  { "bre", "refresh", "Versatile songs" },
  { "bri", "rime of the glacierbreaker", "Versatile songs" },
  { "bth", "thunderclap", "Versatile songs" },
  { "btr", "tremor", "Versatile songs" },
}

local lookup = {}
local names = {}

for _, song_entry in ipairs(songs) do
  local tla = song_entry[1]
  local song_name = song_entry[2]

  if lookup[tla] then
    dbg("duplicate TLA %s ignored", tla)
  else
    lookup[tla] = song_name
    names[#names + 1] = tla
  end
end

local function help()
  if not H then
    local okH, loaded = pcall(require, "helpstyle")
    if okH and type(loaded) == "table" then
      H = loaded
    end
  end

  local footer = string.format(
    "v%s  enabled=%s debug=%s bindings=3  load=%dms",
    VERSION,
    bool_text(enabled),
    bool_text(debug_enabled),
    load_ms
  )

  if H and H.title and H.section and H.line and H.foot then
    rune.echo(H.title(NAME .. "  (alias: " .. SHORT .. ")"))
    rune.echo(H.section("Commands"))
    rune.echo(H.line(NAME, "show this help"))
    rune.echo(H.line(SHORT .. " list [text]", "list songs; optionally filter"))
    rune.echo(H.line(SHORT .. " on|off", "enable or disable song aliases"))
    rune.echo(H.line(SHORT .. " debug on|off", "enable or disable debug messages"))
    rune.echo(H.line(SHORT, "short alias for " .. NAME))
    rune.echo(H.foot(footer))
    return
  end

  rune.echo(NAME .. "  (alias: " .. SHORT .. ")")
  rune.echo("  " .. NAME .. "              show this help")
  rune.echo("  " .. SHORT .. " list [text]  list songs; optionally filter")
  rune.echo("  " .. SHORT .. " on|off       enable or disable song aliases")
  rune.echo("  " .. SHORT .. " debug on|off enable or disable debug messages")
  rune.echo("  " .. SHORT .. "              short alias for " .. NAME)
  rune.echo(footer)
end

local function show_song_list(filter)
  filter = (filter or ""):lower():match("^%s*(.-)%s*$")

  local shown = 0
  say(filter == "" and "configured song TLAs:" or
    "configured song TLAs matching '" .. filter .. "':")

  for _, title in ipairs(GROUP_TITLES) do
    local group_rows = {}

    for _, entry in ipairs(songs) do
      if entry[3] == title then
        local tla = entry[1]
        local song_name = entry[2]
        if filter == ""
          or tla:lower():find(filter, 1, true)
          or song_name:lower():find(filter, 1, true) then
          group_rows[#group_rows + 1] = entry
        end
      end
    end

    if #group_rows > 0 then
      rune.echo(title .. ":")
      for _, entry in ipairs(group_rows) do
        rune.echo("  " .. styled_tla(entry[1]) .. "  " .. entry[2])
        shown = shown + 1
      end
    end
  end

  if shown == 0 then
    rune.echo("  no matching songs")
  end
end

local function handle_command(args)
  ensure_settings()
  local text = tostring(args or ""):lower():match("^%s*(.-)%s*$")

  if text == "on" or text == "off" then
    local value = text == "on"
    update_settings(function(settings)
      settings.enabled = value
    end)
    say(value and "enabled" or "disabled")
    return
  end

  if text == "debug on" or text == "debug off" then
    local value = text == "debug on"
    update_settings(function(settings)
      settings.debug = value
    end)
    say(value and "debug enabled" or "debug disabled")
    return
  end

  local filter = text:match("^list%s*(.-)$")
  if filter ~= nil then
    show_song_list(filter)
    return
  end

  help()
end

-- Bare commands are exact aliases (not slash commands).
rune.alias.exact(NAME, function(args, ctx)
  handle_command(args)
end)

rune.alias.exact(SHORT, function(args, ctx)
  handle_command(args)
end)

-- One regex alias handles every fixed TLA in the songs table.
rune.alias.regex("^(" .. table.concat(names, "|") .. ")$", function(matches, ctx)
  ensure_settings()
  local tla = matches and matches[1]
  local song_name = tla and lookup[tla]

  if not song_name then
    return
  end

  if not enabled then
    dbg("ignored %s (disabled)", tla)
    return
  end

  local command = "play '" .. song_name .. "'"
  dbg("sending: %s", command)
  rune.send(command)
end, { name = "bard-song-tla" })

load_ms = math.floor((os.clock() - LOAD_STARTED) * 1000 + 0.5)

say("v" .. VERSION .. " loaded (" .. NAME .. " or " .. SHORT .. " for help)")

-- Performance: Builds the TLA lookup and regex once at load; helpstyle and
-- saved settings load on first use; no runtime file or network I/O.
-- Security: Only curated song names are sent; command input selects fixed
-- toggles or the list action.
