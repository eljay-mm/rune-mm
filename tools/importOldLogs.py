#!/usr/bin/env python3
"""Import characterLog files from the old log folder to the new one.

Old location: <config>/logs/<character>/<character>_<YYYY-MM-DD>.log
New location: <config>/eljayPlugins/logs/<character>/<character>_<YYYY-MM-DD>.log

Rules:
  * If the destination file does not exist or is empty, move the old file
    there.
  * If the destination file has data, append the old content to it. The
    existing data is kept, and a newline is added first when needed.
  * If the destination already ends with the old content (for example
    after a failed earlier run), do not append it again. Remove the old
    copy only.
  * Remove the old file only after the destination write succeeds.
  * A failed write leaves the old file in place and does not change the
    destination.

Run from any directory:
    python3 tools/importOldLogs.py --config-dir ~/.config/rune [--dry-run]

The default config directory is RUNE_CONFIG_DIR if set, else
~/.config/rune. Exit status 0 means all files were handled. Exit status 1
means a file failed. A failed run is safe to run again.

"""

from pathlib import Path
import argparse
import os
import shutil
import sys
import tempfile

NEW_RELATIVE = Path("eljayPlugins") / "logs"


def make_private_dir(path):
    """Create the folder if needed and use mode 0700 on POSIX."""
    path.mkdir(parents=True, exist_ok=True)
    if os.name == "posix":
        os.chmod(path, 0o700)


def append_file(destination, destination_data, source_data):
    """Write destination data plus source data through a temp file."""
    separator = b""
    if (
        destination_data
        and not destination_data.endswith(b"\n")
        and not source_data.startswith(b"\n")
    ):
        separator = b"\n"

    fd, temp_name = tempfile.mkstemp(
        dir=str(destination.parent), prefix=".import-", suffix=".tmp"
    )
    temp_path = Path(temp_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(destination_data)
            handle.write(separator)
            handle.write(source_data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp_path, destination)
    finally:
        if temp_path.exists():
            temp_path.unlink()


def already_appended(destination_data, source_data):
    """Return True when destination already ends with the old content."""
    # Equal files may be two different logs. Only an earlier append
    # leaves a copy before the old data.
    if (
        not source_data
        or destination_data == source_data
        or not destination_data.endswith(source_data)
    ):
        return False
    before = destination_data[:-len(source_data)]
    return before == b"" or before.endswith(b"\n")


def import_logs(config_dir, dry_run=False):
    """Import files from <config_dir>/logs into <config_dir>/eljayPlugins/logs.

    Return a list of (action, source, destination) rows.
    """
    config_dir = Path(config_dir).expanduser()
    old_root = config_dir / "logs"
    new_root = config_dir / NEW_RELATIVE
    actions = []

    if not old_root.is_dir():
        return actions

    for directory, dirnames, filenames in os.walk(old_root):
        dirnames.sort()
        filenames.sort()
        current = Path(directory)
        for filename in filenames:
            source = current / filename
            if source.is_symlink() or not source.is_file():
                continue
            relative = source.relative_to(old_root)
            destination = new_root / relative

            if not destination.exists():
                if not dry_run:
                    make_private_dir(destination.parent)
                    shutil.move(str(source), str(destination))
                actions.append(("move", source, destination))
                continue

            source_data = source.read_bytes()
            destination_data = destination.read_bytes()
            if not destination_data:
                if not dry_run:
                    destination.unlink()
                    shutil.move(str(source), str(destination))
                actions.append(("move", source, destination))
                continue

            if already_appended(destination_data, source_data):
                if not dry_run:
                    source.unlink()
                actions.append(("drop", source, destination))
                continue

            if not dry_run:
                append_file(destination, destination_data, source_data)
                source.unlink()
            actions.append(("append", source, destination))

    return actions


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Move characterLog files from <config>/logs to "
                    "<config>/eljayPlugins/logs, appending when needed."
    )
    parser.add_argument(
        "--config-dir",
        default=os.environ.get("RUNE_CONFIG_DIR")
        or str(Path.home() / ".config" / "rune"),
        help="Rune config folder (default: RUNE_CONFIG_DIR or ~/.config/rune)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="show what would happen without changing files",
    )
    args = parser.parse_args(argv)

    config_dir = Path(args.config_dir).expanduser()
    old_root = config_dir / "logs"
    if not old_root.is_dir():
        print("No old log folder found at " + str(old_root))
        return 0

    try:
        actions = import_logs(config_dir, dry_run=args.dry_run)
    except OSError as exc:
        print("Import failed: " + str(exc), file=sys.stderr)
        return 1

    if not actions:
        print("No log files found under " + str(old_root))
        return 0

    counts = {}
    for action, source, destination in actions:
        counts[action] = counts.get(action, 0) + 1
        label = action + (" (would)" if args.dry_run else "")
        print(label + ": " + str(source) + " -> " + str(destination))

    summary = ", ".join(
        "{} {}".format(counts[name], name) for name in sorted(counts)
    )
    print(("Dry run: " if args.dry_run else "") + summary)
    return 0


if __name__ == "__main__":
    sys.exit(main())
