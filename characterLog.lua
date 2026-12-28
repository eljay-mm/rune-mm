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

-- Filename: eljayPlugins/characterLog.lua
-- Purpose: Per-character, per-day session logging via rune.log (GMCP name)
-- Version: 2.16
-- Date: 2026-Dec-28
--[[
TODO:
- insert planning notes here between revisions.
]]
-- Changelog:
--   2.16  2026-Dec-28  Create the log folder private (0700 on POSIX) before
--        rune.log.start, so Rune never creates it with default permissions.
--   2.15  2026-Nov-15  Queued writes: the output hook only appends to an in-memory queue,
--        written with one rune.log.write call per flush (1s timer, 200
--        lines, before your own echo, on stop/disconnect/rollover). The
--        pre-name buffer is the same queue. Timer tick is now 1s.
--   2.11-2.13  Marker kept in rune.session (no periodic disk write), resume
--        on the first timer tick, debug persisted, under 16000 bytes.
--   2.0-2.10  Daily files, charname.lua, reload-safe marker, toggles,
--        jmc-style output, load time and char= in the footer.
--
-- How it works:
--   * The character name comes from charname.lua (get / on_change),
--     lowercased for file names; without that module, GMCP Char.Base is
--     used. One log file per character per day, appended on re-login:
--         <config_dir>/logs/<character>/<character>_<YYYY-MM-DD>.log
--     The log folder is created private (0700 on Linux and macOS) before
--     the log starts.
--     A session running past midnight rolls over to the next day's file.
--   * On load/login one row is printed: the full log path, which
--     includes the character name.
--   * Lines seen before the name is known are buffered, then written.
--   * Log lines are queued in memory and written in one rune.log.write
--     call every second (or at 200 lines, or before your own typed echo,
--     on stop, disconnect and midnight rollover), so game output is not
--     tied to disk speed. A client exit or /reload can lose the last
--     second of lines.
--   * Reload-safe: the character name is kept in rune.session (memory
--     only, survives /reload, no disk writes) and cleared on disconnect;
--     the first timer tick after load resumes it and takes over a log
--     already running for that character.
--   * Settings (auto, raw, time) are saved per character; on/off and
--     debug are global. Every save re-reads rune.store first. Prompts and
--     rune.echo output are not logged; Rune's "log-echo" hook still
--     writes your own input.
--
-- Commands (short alias: charlog; bare command shows the summary):
--     charlog on|off          enable / disable the plugin (default on)
--     charlog start | stop    start / stop logging now
--     charlog status | name   show log state / current character name
--     charlog debug [on|off]  toggle debug messages (default off)
--     charlog auto on|off     start logging on login (default on)
--     charlog raw on|off      keep ANSI colours (default on; `less -R`)
--     charlog time on|off     prefix server lines with [HH:MM:SS] (default on)

local T0 = os.clock()
local VERSION = "2.16"

-- Command names: full command and short alias.
local NAME = "characterLog"
local SHORT = "charlog"

local GMCP_PACKAGE = "Char.Base"          -- fallback name source
local TIME_FORMAT = "[%H:%M:%S] "
local PENDING_CAP = 300                  -- queue cap before the name is known
local BATCH = 200                         -- flush when the queue reaches this
local TICK_SECONDS = 1                    -- timer: resume, rollover, flush

-- Store keys keep their original names so saved settings survive renames.
local SESSION_KEY = "charlog.session"
local ENABLED_KEY = "charlog.enabled"
local DEBUG_KEY = "charlog.debug"
local SETTINGS_PREFIX = "charlog.settings."

local okCN, CN = pcall(require, "charname")
if not okCN or type(CN) ~= "table" then CN = nil end

-- helpstyle is loaded on first help (keeps load time down).
local H
local function helpstyle()
    if not H then
        local ok, mod = pcall(require, "helpstyle")
        if ok and type(mod) == "table" then
            H = mod
        else
            local same = function(t) return t end
            H = { title = same, section = same, foot = same,
                  line = function(c, d) return "  " .. c .. "  " .. d end }
        end
    end
    return H
end

local function paint(color, text)
    local fn = rune.style and rune.style[color]
    if type(fn) == "function" then
        local ok, out = pcall(fn, text)
        if ok and out then return out end
    end
    return text
end

local function say(msg) rune.echo(paint("cyan", "[" .. NAME .. "] ") .. msg) end

local debug_on = false                    -- default off
local function dbg(msg)
    if debug_on then rune.echo(paint("blue", "[" .. NAME .. ":debug] ") .. msg) end
end

-- Platform helpers (Windows uses cmd.exe, others a POSIX shell).
local IS_WIN = package.config:sub(1, 1) == "\\"

local function norm(p) return (tostring(p):gsub("\\", "/")) end

-- Quote a path for the shell; nil if it cannot be quoted safely.
local function qpath(p)
    p = tostring(p)
    if IS_WIN then
        if p:find('["%%]') then return nil end
        return '"' .. p:gsub("/", "\\") .. '"'
    end
    return "'" .. (p:gsub("'", "'\\''")) .. "'"
end

-- State
local charname, settings_key, log_dir
local enabled, auto_start, raw_mode, timestamps = true, true, true, true
local started_by_us, writing = false, false
local log_day                             -- YYYY-MM-DD of the file in use
local queue = {}                          -- log lines waiting for a write
local resume_checked = false
local load_ms = 0

-- Timestamp, cached per second.
local last_sec, last_stamp = 0, ""
local function stamp()
    local now = os.time()
    if now ~= last_sec then
        last_sec, last_stamp = now, os.date(TIME_FORMAT, now)
    end
    return last_stamp
end

local function today() return os.date("%Y-%m-%d") end

-- Persistence: re-read, change, save, return the table.

local function saved(key)
    local ok, t = pcall(rune.store.get, key)
    return ok and type(t) == "table" and t or {}
end

local function store_update(key, fn)
    local t = saved(key)
    fn(t)
    pcall(rune.store.set, key, t)
    return t
end

local function apply_enabled(t) enabled = t.on ~= false end

local function apply_opts(t)
    auto_start, raw_mode, timestamps = t.auto ~= false, t.raw ~= false, t.time ~= false
end

local function set_enabled(v)
    apply_enabled(store_update(ENABLED_KEY, function(t) t.on = v end))
end

local function set_opt(field, v)
    if settings_key then
        apply_opts(store_update(settings_key, function(t) t[field] = v end))
    else
        local t = { auto = auto_start, raw = raw_mode, time = timestamps }
        t[field] = v
        apply_opts(t)
    end
end

local function set_debug(v)
    debug_on = store_update(DEBUG_KEY, function(t) t.on = v end).on == true
end

local function load_settings() apply_opts(saved(settings_key)) end

-- One rune.log.write call for everything queued. Before the character is
-- known the queue is kept; with no active log it is dropped.
local function flush()
    if #queue == 0 or not charname then return end
    if writing then rune.log.write(table.concat(queue, "\n")) end
    queue = {}
end

-- Logging control

local function log_path_for(day)
    return string.format("%s/%s_%s.log", log_dir, charname, day)
end

-- Create the log directory private before rune.log.start (logs hold chat).
local function ensure_dir()
    local q = qpath(log_dir)
    if not q then
        say("unsupported characters in log directory: " .. log_dir)
        return false
    end
    -- Parents are created; POSIX directories are private. chmod 700 also
    -- tightens a directory that an earlier run or Rune created already.
    local ok = os.execute(IS_WIN and ("mkdir " .. q .. " >nul 2>&1")
                                   or ("umask 077; mkdir -p " .. q
                                       .. " && chmod 700 " .. q))
    if not (ok == true or ok == 0) then
        dbg("could not create or tighten " .. log_dir)
    end
    dbg("ready " .. log_dir)
    return true
end

local function start_log()
    if not enabled then
        return say("plugin is off; type '" .. SHORT .. " on' first")
    end
    if not charname then
        return say("character name not yet known; try again shortly")
    end
    local active = rune.log.status()
    if active then
        writing = true
        return say("already logging to " .. active)
    end

    local day = today()
    local target = log_path_for(day)
    -- Create the directory first so Rune never creates it with default
    -- permissions.
    if not ensure_dir() then return end
    local path, err = rune.log.start(target, { raw = raw_mode })

    if path then
        started_by_us, writing, log_day = true, true, day
        flush()
        say("logging to " .. path)
    else
        say("could not start log: " .. tostring(err))
    end
end

-- Take over a log already running in this character's directory (e.g.
-- after a reload); otherwise start one when auto-start is on.
local function claim_or_start()
    if not enabled then return end
    local active = rune.log.status()
    if active then
        writing = true
        if log_dir and norm(active):find(norm(log_dir), 1, true) then
            started_by_us = true
            log_day = norm(active):match("(%d%d%d%d%-%d%d%-%d%d)%.log$") or today()
            queue = {}
            say("logging to " .. active)
        end
    elseif auto_start then
        start_log()
    else
        say(charname .. ": auto-start off; type '" .. SHORT .. " start'")
    end
end

local function stop_log(quiet)
    flush()
    if rune.log.stop() then
        started_by_us, writing, log_day = false, false, nil
        if not quiet then say("logging stopped") end
    elseif not quiet then
        say("not logging")
    end
end

-- Character identity (charname.lua, GMCP fallback, or session marker)

local function name_from(data)
    if type(data) == "table" then data = data.name end
    if type(data) == "string" and data ~= "" then return data end
end

-- charname.lua first, otherwise whatever the data carries.
local function current_name(data)
    if CN and CN.get then
        local ok, n = pcall(CN.get)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    return name_from(data)
end

local adopt_name

-- Resume the remembered character once, on the first timer tick after load.
local function check_resume()
    if resume_checked then return end
    resume_checked = true
    local n = rune.session.get(SESSION_KEY)
    if enabled and not charname and n and n ~= "" then adopt_name(n) end
end

-- Housekeeping tick: resume check, status sync, midnight rollover.
local function tick()
    check_resume()
    if not enabled or not charname then return end
    writing = rune.log.status() ~= nil    -- catches logs started elsewhere

    if started_by_us and writing and log_day and today() ~= log_day then
        dbg("midnight rollover from " .. log_day)
        flush()
        rune.log.stop()
        started_by_us, writing, log_day = false, false, nil
        start_log()
    end

    flush()
end

function adopt_name(raw_name)
    local name = tostring(raw_name or ""):gsub("[^%w_-]", "_"):lower()
    if name == "" or name == charname then return end

    if charname and started_by_us and rune.log.status() then
        stop_log(true)                    -- switched characters
    end

    charname = name
    settings_key = SETTINGS_PREFIX .. name
    log_dir = (rune.config_dir or ".") .. "/logs/" .. name
    load_settings()
    rune.session.set(SESSION_KEY, name)
    dbg("character " .. name .. ", log directory " .. log_dir)
    if not auto_start then queue = {} end
    claim_or_start()
end

-- Status and help

local function status_line()
    return string.format(
        "v%s  char=%s on=%s auto=%s raw=%s time=%s debug=%s log=%s load=%dms",
        VERSION, charname or current_name() or "none", tostring(enabled),
        tostring(auto_start), tostring(raw_mode), tostring(timestamps),
        tostring(debug_on), rune.log.status() and "active" or "idle", load_ms)
end

local function show_status()
    local active = rune.log.status()
    say("character: " .. (charname or current_name() or "(not yet known)"))
    say(active and ("logging to " .. active) or "not logging")
    if log_dir then say("log directory: " .. log_dir) end
    say(status_line())
end

local HELP = {
    { " on|off", "enable or disable the plugin" },
    { " start | stop", "start or stop logging now" },
    { " status | name", "show log state / character" },
    { " debug [on|off]", "toggle debug messages" },
    { " auto on|off", "start logging on login" },
    { " raw on|off", "keep ANSI colours (less -R)" },
    { " time on|off", "timestamp logged lines" },
}

local function show_help()
    local h = helpstyle()
    rune.echo(h.title(NAME .. "  (alias: " .. SHORT .. ")"))
    rune.echo(h.section("Commands:"))
    rune.echo(h.line(NAME, "show this help"))
    for _, r in ipairs(HELP) do rune.echo(h.line(SHORT .. r[1], r[2])) end
    rune.echo(h.line(SHORT, "short alias for " .. NAME))
    rune.echo(h.foot(status_line()))
end

-- Name sources and hooks

apply_enabled(saved(ENABLED_KEY))
debug_on = saved(DEBUG_KEY).on == true

-- charname.lua reports login and character switches.
if CN and CN.on_change then
    pcall(CN.on_change, function(_, new)
        if not enabled then return end
        local n = (type(new) == "string" and new ~= "") and new or current_name()
        if n then adopt_name(n) end
    end)
end

-- Sole name source without charname.lua; with it, the nudge that restarts
-- logging when the same character logs back in (on_change stays silent).
if rune.gmcp and rune.gmcp.on then
    pcall(rune.gmcp.on, GMCP_PACKAGE, function(data)
        if not enabled then return end
        local n = name_from(data) or current_name()
        dbg(GMCP_PACKAGE .. " name=" .. tostring(n))
        if n then adopt_name(n) end
    end)
end

-- Replaces Rune's default "log-output" hook so timestamps can be added.
-- Hot path: returns at once when disabled or when no log is active;
-- otherwise it only appends to the queue (flush() does the disk write).
pcall(rune.hooks.disable, "log-output")

rune.hooks.on("output", function(line)
    if not enabled or (charname and not writing) then return end
    local text = raw_mode and line:raw() or line:clean()
    if timestamps then text = stamp() .. text end
    local n = #queue + 1
    queue[n] = text
    if not charname then
        if n > PENDING_CAP then table.remove(queue, 1) end
    elseif n >= BATCH then
        flush()
    end
end, { priority = 200, name = "charlog-output" })

-- Rune's "log-echo" hook (priority 200) writes your typed input at once;
-- flush the queue first (priority 100) so the log keeps its order.
rune.hooks.on("echo", function() flush() end,
    { priority = 100, name = "charlog-flush" })

-- Close our log on disconnect and forget the character, so the next
-- connection starts cleanly when its name arrives.
rune.hooks.on("disconnected", function()
    flush()
    if started_by_us and rune.log.status() then rune.log.stop() end
    started_by_us, writing, log_day, resume_checked = false, false, nil, true
    charname, settings_key, log_dir = nil, nil, nil
    queue = {}
    rune.session.delete(SESSION_KEY)
end, { name = "charlog-disconnected" })

-- Alias: one regex row for the full command and the short alias

local OPTS = {
    auto = { "auto-start" },
    raw = { "raw mode", " (applies to the next log started)" },
    time = { "timestamps" },
}

rune.alias.regex("^(?:" .. NAME .. "|" .. SHORT .. ")(\\s.*)?$", function(m)
    local words = {}
    for w in tostring(m[1] or ""):gmatch("%S+") do words[#words + 1] = w:lower() end
    local action, arg = words[1] or "", words[2]

    if action == "on" or action == "off" then
        set_enabled(action == "on")
        resume_checked = false
        say("plugin " .. (enabled and "ON" or "OFF"))
        if enabled then
            local n = charname or current_name()
            if charname then claim_or_start() elseif n then adopt_name(n) end
        else
            if started_by_us and rune.log.status() then stop_log(true) end
            queue = {}
        end
    elseif action == "start" then start_log()
    elseif action == "stop" then stop_log()
    elseif action == "status" then show_status()
    elseif action == "name" then
        say("character: " .. (charname or current_name() or "(not yet known)"))
    elseif action == "debug" then
        set_debug(arg == "on" or (arg ~= "off" and not debug_on))
        say("debug " .. (debug_on and "ON" or "OFF"))
    elseif OPTS[action] then
        local on = arg ~= "off"
        set_opt(action, on)
        say(OPTS[action][1] .. " " .. (on and "ON" or "OFF") .. (OPTS[action][2] or ""))
    else
        show_help()
    end
end, { name = "charlog" })

-- Init: resume after a reload while connected

writing = rune.log.status() ~= nil
rune.timer.every(TICK_SECONDS, tick, { name = "charlog-tick" })

load_ms = math.floor((os.clock() - T0) * 1000 + 0.5)