#!/usr/bin/env python3
"""Tests for tools/importOldLogs.py."""

from pathlib import Path
import contextlib
import importlib.util
import io
import os
import stat
import tempfile
import unittest
from unittest import mock


TOOLS = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("importOldLogs", TOOLS / "importOldLogs.py")
importOldLogs = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(importOldLogs)


class ImportOldLogsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.config = Path(self.temp.name) / "rune"
        self.old_root = self.config / "logs"
        self.new_root = self.config / "eljayPlugins" / "logs"

    def tearDown(self):
        self.temp.cleanup()

    def write_log(self, root, character, name, data):
        path = root / character / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def test_moves_file_when_destination_is_missing(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-27.log", b"old line\n"
        )
        actions = importOldLogs.import_logs(self.config)
        destination = self.new_root / "tester" / "tester_2026-12-27.log"
        self.assertEqual(actions[0][0], "move")
        self.assertFalse(source.exists())
        self.assertEqual(destination.read_bytes(), b"old line\n")

    def test_moves_file_when_destination_is_empty(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-27.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-27.log", b""
        )
        actions = importOldLogs.import_logs(self.config)
        self.assertEqual(actions[0][0], "move")
        self.assertFalse(source.exists())
        self.assertEqual(destination.read_bytes(), b"old line\n")

    def test_keeps_old_data_and_appends_with_newline(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"new line"
        )
        actions = importOldLogs.import_logs(self.config)
        self.assertEqual(actions[0][0], "append")
        self.assertFalse(source.exists())
        self.assertEqual(destination.read_bytes(), b"new line\nold line\n")

    def test_appends_without_extra_blank_line(self):
        self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"new line\n"
        )
        importOldLogs.import_logs(self.config)
        self.assertEqual(destination.read_bytes(), b"new line\nold line\n")

    def test_identical_content_is_kept_twice(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"same line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"same line\n"
        )
        actions = importOldLogs.import_logs(self.config)
        self.assertEqual(actions[0][0], "append")
        self.assertFalse(source.exists())
        self.assertEqual(destination.read_bytes(), b"same line\nsame line\n")

    def test_already_appended_content_is_not_added_again(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"new line\nold line\n"
        )
        actions = importOldLogs.import_logs(self.config)
        self.assertEqual(actions[0][0], "drop")
        self.assertFalse(source.exists())
        self.assertEqual(destination.read_bytes(), b"new line\nold line\n")

    def test_dry_run_changes_nothing(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"new line\n"
        )
        actions = importOldLogs.import_logs(self.config, dry_run=True)
        self.assertEqual(actions[0][0], "append")
        self.assertTrue(source.exists())
        self.assertEqual(destination.read_bytes(), b"new line\n")

    def test_second_run_finds_nothing(self):
        self.write_log(
            self.old_root, "tester", "tester_2026-12-27.log", b"old line\n"
        )
        first = importOldLogs.import_logs(self.config)
        second = importOldLogs.import_logs(self.config)
        self.assertEqual(len(first), 1)
        self.assertEqual(second, [])

    def test_failed_append_keeps_old_file_and_destination(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"new line\n"
        )
        with mock.patch.object(importOldLogs.os, "replace", side_effect=OSError("full")):
            with contextlib.redirect_stderr(io.StringIO()) as err:
                result = importOldLogs.main(["--config-dir", str(self.config)])
        self.assertEqual(result, 1)
        self.assertIn("Import failed", err.getvalue())
        self.assertTrue(source.exists())
        self.assertEqual(destination.read_bytes(), b"new line\n")
        leftovers = list(destination.parent.glob(".import-*.tmp"))
        self.assertEqual(leftovers, [])

    def test_unlink_failure_is_safe_to_retry_without_duplicates(self):
        source = self.write_log(
            self.old_root, "tester", "tester_2026-12-28.log", b"old line\n"
        )
        destination = self.write_log(
            self.new_root, "tester", "tester_2026-12-28.log", b"new line\n"
        )
        with mock.patch.object(Path, "unlink", side_effect=OSError("locked")):
            with self.assertRaises(OSError):
                importOldLogs.import_logs(self.config)
        self.assertTrue(source.exists())
        self.assertEqual(destination.read_bytes(), b"new line\nold line\n")

        actions = importOldLogs.import_logs(self.config)
        self.assertEqual(actions[0][0], "drop")
        self.assertFalse(source.exists())
        self.assertEqual(destination.read_bytes(), b"new line\nold line\n")

    @unittest.skipUnless(os.name == "posix", "POSIX directory mode check")
    def test_new_character_folder_is_private(self):
        self.write_log(
            self.old_root, "tester", "tester_2026-12-27.log", b"old line\n"
        )
        importOldLogs.import_logs(self.config)
        mode = stat.S_IMODE((self.new_root / "tester").stat().st_mode)
        self.assertEqual(mode, 0o700)


if __name__ == "__main__":
    unittest.main()
