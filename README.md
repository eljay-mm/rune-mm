# rune-mm

Eljay's collection of Lua plugins for the [Rune](https://runemud.com) MUD client
([mmcdole/rune on GitHub](https://github.com/mmcdole/rune)), extending horstgs' base
configuration for [Materia Magica](https://www.materiamagica.com) (MM).

Developed with Rune running in the [Ghostty](https://ghostty.org) terminal on Debian 13.
The plugins are written to work on Linux, macOS and Windows; see [Windows notes](#windows-notes) for the few caveats.

## Requirements

- The Rune client (https://runemud.com and https://github.com/mmcdole/rune).
- horstgs' Rune configuration (https://github.com/horstgs/rune-materiamagica-public) for Materia Magica. It provides `helpstyle`, used by the
  plugins' help screens, `charname.lua` (the shared character-name module), and the
  mapper (`mapper.lua` and friends) that some plugins build on.
- A terminal that supports OSC 52 (clipboard) and OSC 8 (hyperlinks). Ghostty does; open
  links with **Ctrl+Shift+click**. For clipboard copies, Ghostty needs
  `clipboard-write = allow` in its config.

## Installation: Linux / macOS

Your Rune config directory is `~/.config/rune`. Put the plugins in its `eljayPlugins` subdirectory:

```
git clone https://github.com/eljay-mm/rune-mm.git ~/.config/rune/eljayPlugins
```

Then append this line to `~/.config/rune/personal.lua`, within the bottom section entitled `after= function ()` and before `end,`:

```
require("eljayPlugins/initEljay")
```

To update later: `cd ~/.config/rune/eljayPlugins && git pull`, then restart Rune or /reload.

## Installation: Windows (download ZIP)

1. Find your Rune config folder, the folder that already contains `init.lua` and
   `personal.lua` from horstgs' configuration. Depending on how Rune was set up this
   is typically `%USERPROFILE%\.config\rune` or `%APPDATA%\rune`. (The client exposes
   the path to plugins as `rune.config_dir`.)

2. On the repository page, choose **Code > Download ZIP**, or open
   `https://github.com/eljay-mm/rune-mm/archive/refs/heads/main.zip`.

3. Extract the ZIP. It unpacks to a folder named `rune-mm-main`.

4. Create a folder named `eljayPlugins` inside your Rune config folder and move the `.lua`
   files from `rune-mm-main` into it. The files must sit directly in `eljayPlugins`, for
   example `...\rune\eljayPlugins\initEljay.lua`, not in a nested `rune-mm-main` folder.

5. Open `personal.lua` in a text editor (Notepad is fine) and add this line within the
   bottom section entitled `after= function ()`, before `end,`. Use forward slashes,
   even on Windows:

   ```
   require("eljayPlugins/initEljay")
   ```

6. Restart Rune or /reload.

To update, download a fresh ZIP and copy the new `.lua` files over the old ones.

## Disabling a plugin

`initEljay.lua` loads every plugin named in its `PLUGINS` list, in order. To disable a
plugin, either turn it off using the command syntax (e.g. `shopListPicker off`), or:

1. Open `eljayPlugins/initEljay.lua` in a text editor.

2. Put `--` at the start of that plugin's line in the `PLUGINS` list (or delete the line),
   for example:

   ```
   local PLUGINS = {
     "eqdbResultsPicker",
     -- "hangmanSolver",
     "highlights",
   }
   ```

3. Save the file and restart Rune (or /reload to reload your config).

To enable it again, remove the `--`. Things to know:

- Each plugin loads under `pcall`, so one that fails is skipped and the plugins after it
  still load. At start-up `initEljay` prints one row, `[initEljay] vX.Y  loaded N/M plugins`,
  and only if something broke it adds a `failed to load <name>: <error>` row per failed
  plugin. You only need to disable a plugin yourself if you don't want it.
- A plugin only runs if it is listed in `PLUGINS`. A `.lua` file that is present but not
  listed (for example a newly added one) stays off until you add its name.
- The list is alphabetical. Only move a plugin lower if it depends on another one having
  loaded first.
- Plugins that provide an on/off command (for example `hangmanSolver on|off` or
  `shopListPicker on|off`) can be switched off and on without editing any file; the
  state is remembered across restarts. See each plugin's help screen.
- If Rune stops at start-up with a timeout ("runaway loop"), a plugin is stuck in an
  endless loop, which `pcall` cannot catch. Set `DEBUG = true` at the top of
  `initEljay.lua`: it appends `loading <name>` and `ok <name>` lines to a new private
  progress file in your temp folder (on Linux and macOS `mktemp` makes the file; on
  Windows its name includes your user name), the load row then shows the full path,
  and the last `loading` line without an `ok` is the plugin that hangs. Set `DEBUG` back
  to `false` afterwards.

## Plugins

This table documents the plugin files in the repository. `initEljay.lua` determines
which ones load; plugins commented out in its `PLUGINS` list are not enabled by default.

| Plugin                    | What it does                                                                                                         |
| ------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `annwnQuestSearch.lua`    | Looks up the quest you are reading about on annwn.info, as a clipboard copy and clickable link.                      |
| `bardSongTLAs.lua`        | Bard songs with three-letter acronyms.                                                                               |
| `basicAliases.lua`        | General-purpose aliases and triggers for all characters.                                                             |
| `characterLog.lua`        | Per-character, per-day session logging, named by charname.lua.                                                       |
| `clipCommandOutput.lua`   | Copies the output of a command to the clipboard.                                                                     |
| `combatEventsTracker.lua` | Combat events and status tracker.                                                                                    |
| `druidSpellTLAs.lua`      | Druid invoke and evoke spells with three-letter acronyms.                                                            |
| `eqdbResultsPicker.lua`   | Turns equipment search results into a picker that runs `eqlookup`.                                                   |
| `gotoAliases.lua`         | Aliases to run to gates, quest masters, banks, post offices and other places in the town you are in.                 |
| `hangmanSolver.lua`       | Solves hangman puzzles using an online solver (needs `curl`).                                                        |
| `herbAliases.lua`         | Provides short aliases for Herbalism mixing, throwing and eating.                                                    |
| `highlights.lua`          | Highlights notable items and mobs in game output for easy recognition based on static config for all characters.     |
| `highlightCustom.lua`     | Highlight words and phrases in game output on the fly per-character.                                                 |
| `jmcSolver.lua`           | Solves the Joint Magical Consortium mirror puzzle locally and lists every solution.                                  |
| `lootableTracker.lua`     | Tracks lootable reset times and shows when items are ready again.                                                    |
| `mapperShortKeys.lua`     | Keyboard shortcuts for mapper.                                                                                       |
| `megaQuestSearch.lua`     | Looks up a quest by Quest ID on the Megaleios wiki.                                                                  |
| `missingAffects.lua`      | Shows which wanted affects are missing from your current affects.                                                    |
| `oocWikiSearch.lua`       | Searches the Materia Magica OOC wiki.                                                                                |
| `researchNotesPicker.lua` | Searchable picker over the research thesis list, built for repeat purchases, which handles your notes automatically. |
| `shopListPicker.lua`      | Picker over shop lists (not thesis shops), including quest shops, that identifies or buys your selection.            |
| `spellTLAs.lua`           | General spell three-letter aliases, optionally targetable.                                                           |
| `vitalsChanges.lua`       | Shows HP, SP and ST changes in the main window.                                                                      |

`initEljay.lua` is the loader, not a plugin; see [Disabling a plugin](#disabling-a-plugin).

`myExamplePlugin.lua` is an example/template, not a ready-to-use plugin, so it is not
included in the table or loader list. `initEljay-splitScreen.lua` is an alternate loader,
not a plugin.

Each plugin's header comment has its full "How it works" description, its commands and
its changelog. Typing a plugin's command on its own prints a help summary.

## Conventions

Every plugin follows the same house style (the full guidelines are in
[CONTRIBUTING.md](CONTRIBUTING.md)):

- **Header:** the GPL-3.0-or-later license notice, then `Filename`, `Purpose`, `Version`,
  `Date`, a TODO block, a short changelog, then "How it works", "Commands" and "Tweaks"
  sections.
- **Help:** typing a plugin's command on its own prints a summary using `helpstyle`; the
  last row shows the plugin's version, current settings and load time.
- **Toggles:** a debug toggle (off by default) and an on/off toggle for the plugin's
  triggers.
- **Settings:** saved with `rune.store`, not in separate config files.
- **Commands:** defined without a `/` prefix, so you type `clip`, not `/clip`. A plugin's
  main command is named after the plugin and may have a short alias, for example
  `lootableTracker` and `loot`, or `characterLog` and `charlog`.
- **Output:** one row on load, with the plugin name as a coloured prefix.
- **Naming:** `eljayPlugins/<camelName>.lua`, no prefix.
- **Size:** large data or rarely used code moves into a helper module that is loaded on
  first use.
- **Compatibility:** plugins avoid platform-specific calls where they can, so they run on
  Linux, macOS and Windows.

Older plugins are being brought up to this standard as they are revised.

## Windows notes

- `hangmanSolver.lua` works on Windows: it uses `curl.exe`, which is included with
  current versions of Windows 10 and 11, and `cmd.exe` quoting.
- `characterLog.lua` works on Windows: it creates its log folder with `cmd.exe`'s
  `mkdir` (Linux and macOS use `mkdir -p` with a private umask, then `chmod 700`). Two differences:
  - A config path containing `"` or `%` is refused with a message, because it cannot be
    quoted safely for `cmd.exe`.
  - Windows does not get the private-folder permissions Linux does; the logs inherit
    your user profile's permissions, and they hold chat, so keep them there.
- Logs keep ANSI colour codes by default (`charlog raw on`). Open them in a viewer that
  understands ANSI colours, or run `charlog raw off` for plain text. On Linux and macOS
  `less -R` works.
- `initEljay.lua` needs nothing special on Windows: its debug progress file goes
  to your `TEMP` folder automatically (`TMPDIR` on Linux and macOS, `/tmp` as a last
  resort), and its install line is the same as on Linux.
- Clipboard features (`clipCommandOutput` and the link and clipboard helpers) need a
  terminal with OSC 52 support.

## Notes

- `characterLog.lua` writes under `<config>/eljayPlugins/logs/`, inside this repo.
  The repo's `.gitignore` ignores `logs/`, so session logs are not committed.
- To move logs from the old `<config>/logs/` folder, run
  `python3 tools/importOldLogs.py --config-dir ~/.config/rune`. On Windows pass your Rune
  config path instead. The tool moves a log when the new path is empty, and appends the
  old content when a log already exists at the new path. It never overwrites existing
  log data. Add `--dry-run` to preview the changes.
- If a plugin fails to load, look for the `[initEljay] failed to load <name>` row under
  the start-up summary, then fix the plugin or comment out its name in the `PLUGINS` list.

## Credits

- [Rune](https://runemud.com) by mmcdole (https://github.com/mmcdole/rune).
- Base Materia Magica configuration, `mapper.lua`, `helpstyle` and `charname.lua` by horstgs (https://github.com/horstgs/rune-materiamagica-public).
- Many plugins were inspired by MUSHclient XML plugins by Elbereth, Enelya, Ferdinand, Oona, or Ruthgul.

## Provenance

Some plugins here were inspired by MUSHclient XML plugins by Elbereth, Enelya, Ferdinand,
Oona, or Ruthgul. Those original plugins state no license, and they are not part of this
repository. The GPL-3.0-or-later license in this repository covers the code in this
repository.

## License

rune-mm, Eljay's collection of Lua plugins for the Rune MUD client.
Copyright (C) 2026 eljay-mm

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <https://www.gnu.org/licenses/>.

See [LICENSE](LICENSE) for the full license text.
