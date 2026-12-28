#!/usr/bin/env python3
"""Check GPL notices, headers, metadata, loader lists and README consistency.

Checks:
  * every .lua file starts with the exact GPL-3.0-or-later notice, then a blank line
  * every plugin header has Filename, Purpose, Version and Date in order,
    followed by one TODO block in the standard form and then Changelog
  * the header Version matches the local VERSION constant, VERSION is used
    in code, and no hardcoded "vX.Y" string differs from the header Version
  * the top changelog entry starts with the header Version and Date
  * every plugin file is named in a loader's PLUGINS list (active or commented
    out), every PLUGINS entry has a .lua file, both loaders list the same
    plugins apart from the intentional differences in
    INTENTIONAL_LOADER_DIFFERENCES, and README plugin table rows match the
    plugin files
  * the header template in CONTRIBUTING.md matches
  * the README.md license text matches the notice

Run from any directory:
    python3 tools/checkHeaders.py

Exit status 0 means all checks pass. Exit status 1 means a check failed.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent

NOTICE = [
    "-- rune-mm, Eljay's collection of Lua plugins for the Rune MUD client.",
    "-- Copyright (C) 2026 eljay-mm",
    "--",
    "-- This program is free software: you can redistribute it and/or modify",
    "-- it under the terms of the GNU General Public License as published by",
    "-- the Free Software Foundation, either version 3 of the License, or",
    "-- (at your option) any later version.",
    "--",
    "-- This program is distributed in the hope that it will be useful,",
    "-- but WITHOUT ANY WARRANTY; without even the implied warranty of",
    "-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the",
    "-- GNU General Public License for more details.",
    "--",
    "-- You should have received a copy of the GNU General Public License",
    "-- along with this program.  If not, see <https://www.gnu.org/licenses/>.",
]

# Config template: the notice is required, the plugin header is not.
NO_PLUGIN_HEADER = {"personal.lua"}

# The example has a header but is not a ready-to-use plugin.
EXAMPLE_FILES = {"myExamplePlugin.lua"}
LOADERS = ("initEljay.lua", "initEljay-splitScreen.lua")
NOT_PLUGIN_FILES = NO_PLUGIN_HEADER | EXAMPLE_FILES | set(LOADERS)

# Plugins listed in only one loader's PLUGINS list on purpose: name -> loader.
INTENTIONAL_LOADER_DIFFERENCES = {
    # Changes the pane layout, so it runs only with the split-screen loader.
    "combatEventsTracker": "initEljay-splitScreen.lua",
}

HEADER_FIELDS = ("Filename", "Purpose", "Version", "Date")

TEMPLATE_HEADER = [
    "-- Filename: eljayPlugins/<camelName>.lua",
    "-- Purpose: ...",
    "-- Version: x.y",
    "-- Date: YYYY-Mon-DD",
    "--[[",
    "TODO:",
    "- insert planning notes here between revisions.",
    "]]",
    "-- Changelog:",
    "--   x.y  YYYY-Mon-DD  ...",
]

VERSION_RE = re.compile(r"^\d+\.\d+$")
DATE_RE = re.compile(r"^\d{4}-[A-Z][a-z]{2}-\d{2}$")
CONST_RE = re.compile(r'^\s*local\s+VERSION\s*=\s*"([^"]+)"')
CHANGELOG_TOP_RE = re.compile(r"^--   (\d+\.\d+)\s+(\d{4}-[A-Z][a-z]{2}-\d{2})(?=\s|$)")
PLUGINS_START = "local PLUGINS = {"
PLUGINS_ENTRY_RE = re.compile(r'^\s*(--)?\s*"([^"]+)"\s*,?\s*(?:--.*)?$')
README_ROW_RE = re.compile(r"^\|\s*`([^`]+)`\s*\|")


def check_notice(lines, rel, issues):
    for index, expected in enumerate(NOTICE):
        if index >= len(lines):
            issues.append(f"{rel}: GPL notice is missing line {index + 1}")
            return False
        if lines[index] != expected:
            issues.append(f"{rel}:{index + 1}: GPL notice line {index + 1} must be {expected!r}")
            return False
    blank_line = len(NOTICE) + 1
    if len(lines) < blank_line or lines[len(NOTICE)] != "":
        issues.append(f"{rel}:{blank_line}: expected a blank line after the GPL notice")
        return False
    return True


def check_header(path, lines, rel, issues):
    """Check the header order. Return the header Version value, if present."""
    base = len(NOTICE) + 1
    found = {}
    for offset, field in enumerate(HEADER_FIELDS):
        index = base + offset
        lineno = index + 1
        prefix = f"-- {field}: "
        if (
            index >= len(lines)
            or not lines[index].startswith(prefix)
            or not lines[index][len(prefix):].strip()
        ):
            issues.append(
                f"{rel}:{lineno}: expected '-- {field}: ...' as header line "
                f"{offset + 1} after the GPL notice"
            )
            continue
        found[field] = lines[index][len(prefix):].strip()

    filename = found.get("Filename")
    if filename and filename != f"eljayPlugins/{path.name}":
        issues.append(f"{rel}:{base + 1}: Filename must be eljayPlugins/{path.name}")

    version = found.get("Version")
    if version and not VERSION_RE.match(version):
        issues.append(f"{rel}:{base + 3}: Version must have the form x.y, not {version!r}")
        version = None

    date = found.get("Date")
    if date and not DATE_RE.match(date):
        issues.append(f"{rel}:{base + 4}: Date must have the form YYYY-Mon-DD, not {date!r}")

    # One TODO block directly after Date and directly before Changelog:
    #   --[[
    #   TODO:
    #   - note
    #   ]]
    todo = base + 4
    if todo >= len(lines) or lines[todo] != "--[[":
        issues.append(f"{rel}:{todo + 1}: expected '--[[' directly after the Date line")
        return version
    if todo + 1 >= len(lines) or lines[todo + 1] != "TODO:":
        issues.append(f"{rel}:{todo + 2}: expected 'TODO:' on the line after '--[['")
        return version
    close = next((i for i in range(todo + 2, len(lines)) if lines[i] == "]]"), None)
    if close is None:
        issues.append(f"{rel}:{todo + 1}: TODO block must end with ']]' on its own line")
        return version
    if close == todo + 2:
        issues.append(f"{rel}:{todo + 1}: TODO block needs a '- ' note or the placeholder line")
    for i in range(todo + 2, close):
        if not lines[i].startswith("- "):
            issues.append(f"{rel}:{i + 1}: TODO note must start with '- '")
            break
    if close + 1 >= len(lines) or lines[close + 1] != "-- Changelog:":
        issues.append(f"{rel}:{close + 2}: expected '-- Changelog:' directly after the TODO block")
    return version


def check_version(rel, lines, header_version, issues):
    consts = []
    for index, line in enumerate(lines):
        match = CONST_RE.match(line)
        if match:
            consts.append((index + 1, match.group(1)))
    if not consts:
        issues.append("{}: missing 'local VERSION = \"x.y\"'".format(rel))
        return
    if len(consts) > 1:
        issues.append(f"{rel}:{consts[1][0]}: more than one 'local VERSION' constant")
        return
    const_line, const_value = consts[0]
    if header_version and const_value != header_version:
        issues.append(
            f"{rel}:{const_line}: local VERSION \"{const_value}\" does not match "
            f"header Version {header_version}"
        )

    uses = 0
    for index, line in enumerate(lines, 1):
        if index == const_line:
            continue
        code = line.split("--", 1)[0]
        if re.search(r"\bVERSION\b", code):
            uses += 1
        match = re.search(r'["\']v(\d+\.\d+)', code)
        if match and header_version and match.group(1) != header_version:
            issues.append(
                f"{rel}:{index}: hardcoded version 'v{match.group(1)}' does not match "
                f"header Version {header_version}; use VERSION"
            )
    if uses == 0:
        issues.append(f"{rel}:{const_line}: VERSION is not used in code (help footer and load row)")


def check_changelog(rel, lines, header_version, issues):
    """Check that the top changelog entry matches the header Version and Date."""
    start = next((i for i, line in enumerate(lines) if line == "-- Changelog:"), None)
    if start is None:
        return  # check_header already reports the missing Changelog line
    date_index = len(NOTICE) + 4
    header_date = (
        lines[date_index][len("-- Date: "):].strip()
        if date_index < len(lines) and lines[date_index].startswith("-- Date: ")
        else None
    )
    index = start + 1
    if index >= len(lines) or not lines[index].startswith("--   "):
        issues.append(
            f"{rel}:{index + 1}: expected the top changelog entry "
            "'--   x.y  YYYY-Mon-DD  ...' directly after '-- Changelog:'"
        )
        return
    match = CHANGELOG_TOP_RE.match(lines[index])
    if not match:
        issues.append(
            f"{rel}:{index + 1}: top changelog entry must start with "
            "'--   x.y  YYYY-Mon-DD  ...'"
        )
        return
    version, date = match.groups()
    if header_version and version != header_version:
        issues.append(
            f"{rel}:{index + 1}: top changelog version {version} does not match "
            f"header Version {header_version}"
        )
    if header_date and date != header_date:
        issues.append(
            f"{rel}:{index + 1}: top changelog date {date} does not match "
            f"header Date {header_date}"
        )


def check_doc_template(doc, issues):
    path = ROOT / doc
    if not path.exists():
        issues.append(f"{doc}: file is missing")
        return
    text = path.read_text(encoding="utf-8")
    marker = "```lua\n"
    if marker not in text:
        issues.append(f"{doc}: no ```lua header template found")
        return
    block = text.split(marker, 1)[1].split("\n```", 1)[0].splitlines()
    expected = NOTICE + [""] + TEMPLATE_HEADER
    for index, line in enumerate(expected, 1):
        if index > len(block) or block[index - 1] != line:
            issues.append(f"{doc}: header template line {index} must be {line!r}")
            return


def check_readme(issues):
    path = ROOT / "README.md"
    if not path.exists():
        issues.append("README.md: file is missing")
        return
    text = path.read_text(encoding="utf-8")
    notice = "\n".join(line[3:] if line != "--" else "" for line in NOTICE)
    if notice not in text:
        issues.append("README.md: License section does not match the GPL notice in the .lua files")


def read_plugins(loader, issues):
    """Return (name, line number, active) rows from a loader's PLUGINS list."""
    path = ROOT / loader
    if not path.exists():
        issues.append(f"{loader}: loader file is missing")
        return []
    lines = path.read_text(encoding="utf-8").splitlines()
    start = next((i for i, line in enumerate(lines) if line.strip() == PLUGINS_START), None)
    if start is None:
        issues.append(f"{loader}: no 'local PLUGINS = {{' list found")
        return []
    entries = []
    for index in range(start + 1, len(lines)):
        stripped = lines[index].strip()
        if stripped == "}":
            return entries
        match = PLUGINS_ENTRY_RE.match(lines[index])
        if match:
            commented, name = match.groups()
            entries.append((name, index + 1, commented is None))
    issues.append(f"{loader}:{start + 1}: PLUGINS list has no closing '}}'")
    return entries


def check_plugin_lists(lua_files, issues):
    """Check PLUGINS lists against the plugin files. Return the plugin filenames."""
    plugin_files = sorted(path.name for path in lua_files if path.name not in NOT_PLUGIN_FILES)
    plugin_names = {filename[:-4] for filename in plugin_files}
    listed = {}
    for loader in LOADERS:
        entries = read_plugins(loader, issues)
        listed[loader] = {name: active for name, _, active in entries}
        names = [name for name, _, _ in entries]
        if names != sorted(names, key=str.lower):
            issues.append(
                f"{loader}: PLUGINS entries are not in alphabetical order"
            )
        for name, lineno, active in entries:
            if not (ROOT / f"{name}.lua").exists():
                note = "" if active else " (commented out)"
                issues.append(f'{loader}:{lineno}: PLUGINS entry "{name}"{note} has no file {name}.lua')
            elif name not in plugin_names:
                note = "" if active else " (commented out)"
                issues.append(
                    f'{loader}:{lineno}: PLUGINS entry "{name}"{note} does not name a plugin file'
                )

    first, second = LOADERS
    for name in sorted(set(listed[first]) | set(listed[second])):
        first_state = listed[first].get(name)
        second_state = listed[second].get(name)
        if first_state is not None and second_state is not None:
            if first_state != second_state:
                issues.append(
                    f'{first} and {second}: PLUGINS entry "{name}" must be active or '
                    "commented out in both loaders"
                )
            continue
        present, absent = (first, second) if first_state is not None else (second, first)
        if INTENTIONAL_LOADER_DIFFERENCES.get(name) == present:
            continue
        issues.append(
            f'{absent}: PLUGINS list does not name "{name}", which {present} lists; '
            "add it to both loaders or record an intentional difference"
        )

    for name, expected_loader in INTENTIONAL_LOADER_DIFFERENCES.items():
        for loader in LOADERS:
            state = listed[loader].get(name)
            if loader == expected_loader:
                if state is not True:
                    issues.append(
                        f'{loader}: intentional difference "{name}" must be active here'
                    )
            elif state is not None:
                issues.append(
                    f'{loader}: "{name}" is not expected here; '
                    f"INTENTIONAL_LOADER_DIFFERENCES assigns it to {expected_loader}"
                )

    named = set(listed[first]) | set(listed[second])
    for filename in plugin_files:
        if filename[:-4] not in named:
            issues.append(
                f"{filename}: plugin file is not named in any PLUGINS list "
                f"({', '.join(LOADERS)}); add it or comment it out to disable it"
            )
    return plugin_files


def check_readme_plugins(plugin_files, issues):
    """Check that README plugin table rows match the plugin files."""
    path = ROOT / "README.md"
    if not path.exists():
        return
    lines = path.read_text(encoding="utf-8").splitlines()
    start = next((i for i, line in enumerate(lines) if line.strip() == "## Plugins"), None)
    if start is None:
        issues.append("README.md: no '## Plugins' section found")
        return
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
    rows = {}
    for index in range(start + 1, end):
        match = README_ROW_RE.match(lines[index])
        if not match:
            continue
        filename = match.group(1)
        if filename in rows:
            issues.append(f"README.md:{index + 1}: duplicate plugin row for {filename}")
            continue
        rows[filename] = index + 1
    for filename in plugin_files:
        if filename not in rows:
            issues.append(f"README.md: plugin table is missing a row for {filename}")
    for filename, lineno in sorted(rows.items(), key=lambda item: item[1]):
        if filename not in plugin_files:
            issues.append(f"README.md:{lineno}: plugin table row {filename} does not match a plugin file")


def main():
    issues = []
    lua_files = sorted(ROOT.glob("*.lua"))
    if not lua_files:
        issues.append("no .lua files found in the repository root")

    for path in lua_files:
        rel = path.name
        lines = path.read_text(encoding="utf-8").splitlines()
        notice_ok = check_notice(lines, rel, issues)
        if rel in NO_PLUGIN_HEADER:
            continue
        if notice_ok:
            header_version = check_header(path, lines, rel, issues)
        else:
            header_version = next(
                (
                    line[len("-- Version: "):].strip()
                    for line in lines
                    if line.startswith("-- Version: ")
                ),
                None,
            )
        check_version(rel, lines, header_version, issues)
        check_changelog(rel, lines, header_version, issues)

    plugin_files = check_plugin_lists(lua_files, issues)
    check_doc_template("CONTRIBUTING.md", issues)
    check_readme(issues)
    check_readme_plugins(plugin_files, issues)

    if issues:
        for issue in issues:
            print(issue)
        print(f"FAILED: {len(issues)} problem(s)")
        return 1
    print(
        f"OK: {len(lua_files)} .lua files, PLUGINS lists, README.md plugin rows, "
        "top changelog entries, CONTRIBUTING.md header template and README.md "
        "license notice match"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
