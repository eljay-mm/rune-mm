#!/usr/bin/env python3
"""Tests for tools/checkHeaders.py."""

from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


REPO = Path(__file__).resolve().parent.parent


class CheckHeadersTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        for name in ("README.md", "CONTRIBUTING.md", "LICENSE"):
            shutil.copy2(REPO / name, self.root / name)
        for path in REPO.glob("*.lua"):
            shutil.copy2(path, self.root / path.name)
        (self.root / "tools").mkdir()
        shutil.copy2(
            REPO / "tools" / "checkHeaders.py",
            self.root / "tools" / "checkHeaders.py",
        )

    def tearDown(self):
        self.temp.cleanup()

    def run_checker(self):
        return subprocess.run(
            [sys.executable, "tools/checkHeaders.py"],
            cwd=self.root,
            capture_output=True,
            text=True,
        )

    def edit(self, name, old, new):
        path = self.root / name
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1), encoding="utf-8")

    def assert_fails(self, expected):
        result = self.run_checker()
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 1, msg=output)
        self.assertIn(expected, result.stdout)

    def test_valid_fixture_passes(self):
        result = self.run_checker()
        self.assertEqual(result.returncode, 0, msg=result.stdout + result.stderr)
        self.assertTrue(result.stdout.startswith("OK:"))

    def test_missing_license_notice(self):
        path = self.root / "annwnQuestSearch.lua"
        lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
        self.assertTrue(lines[0].startswith("-- rune-mm"))
        path.write_text("".join(lines[1:]), encoding="utf-8")
        self.assert_fails("GPL notice line 1 must be")

    def test_bad_header_order(self):
        self.edit(
            "annwnQuestSearch.lua",
            "-- Version: 2.11\n-- Date: 2026-Dec-28\n",
            "-- Date: 2026-Dec-28\n-- Version: 2.10\n",
        )
        self.assert_fails("expected '-- Version: ...'")

    def test_wrong_changelog_date(self):
        self.edit(
            "annwnQuestSearch.lua",
            "--   2.11  2026-Dec-28  Header command",
            "--   2.10  2026-Dec-24  The header",
        )
        self.assert_fails(
            "top changelog date 2026-Dec-24 does not match header Date 2026-Dec-28"
        )

    def test_missing_readme_row(self):
        path = self.root / "README.md"
        lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
        kept = [line for line in lines if not line.startswith("| `annwnQuestSearch.lua`")]
        self.assertEqual(len(kept), len(lines) - 1)
        path.write_text("".join(kept), encoding="utf-8")
        self.assert_fails("plugin table is missing a row for annwnQuestSearch.lua")

    def test_loader_list_missing_plugin(self):
        self.edit("initEljay-splitScreen.lua", '  "basicAliases",\n', "")
        self.assert_fails(
            'initEljay-splitScreen.lua: PLUGINS list does not name "basicAliases"'
        )

    def test_loader_list_active_mismatch(self):
        self.edit(
            "initEljay-splitScreen.lua",
            '  "basicAliases",\n',
            '--  "basicAliases",\n',
        )
        self.assert_fails(
            'PLUGINS entry "basicAliases" must be active or commented out in both loaders'
        )


if __name__ == "__main__":
    unittest.main()
