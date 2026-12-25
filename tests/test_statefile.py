"""A broken state file is kept before it is replaced (cli/loft/statefile.py)."""

from __future__ import annotations

import json
import os
import tempfile
import unittest
from pathlib import Path

from loft import cleaner, kdeidle, keys, spotify, wallsets
from loft.facets import appearance

BROKEN = '{"perTheme": {"loft": {"wallpaper": "/pictures/a'


class KeepBroken(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.state = Path(d.name)

    def check(self, path: Path, save, content: str = BROKEN):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        save()
        self.assertIsInstance(json.loads(path.read_text()), dict)
        kept = [p.read_text() for p in path.parent.glob(f"{path.name}.broken*")]
        self.assertIn(content, kept)
        save()  # what it wrote is fine: no more copies
        self.assertEqual(len(kept), len(list(path.parent.glob(f"{path.name}.broken*"))))

    def test_shell_settings(self):
        f = wallsets.shell_file(self.state)
        self.check(f, lambda: wallsets.save_shell(self.state, {"dock": {}}))
        self.check(f, lambda: wallsets.save_shell(self.state, {"dock": {}}), "[1, 2]")
        self.assertEqual(len(list(f.parent.glob("*.broken*"))), 2)

    def test_appearance(self):
        self.check(appearance.path(self.state), lambda: appearance.save(self.state, appearance.load(self.state)))

    def test_lock_and_sleep(self):
        self.check(kdeidle.policy_file(self.state), lambda: kdeidle.import_policy(self.state, caps={"suspend": True, "hibernate": False, "vm": False}))

    def test_keyboard(self):
        self.check(keys.config_file(self.state), lambda: keys.set_leave_alone(self.state, "kitty", True))

    def test_spotify(self):
        self.check(spotify.settings_file(self.state), lambda: spotify.save_settings(self.state, follow=False))

    def test_cleaner(self):
        old = os.environ.get("LOFT_STATE_DIR"), cleaner.config_file
        cleaner.config_file = lambda: self.state / "cleaner.json"
        self.addCleanup(setattr, cleaner, "config_file", old[1])
        self.check(cleaner.config_file(), lambda: cleaner.save_config(cleaner.load_config()))

    def test_missing_and_empty_files_have_nothing_to_keep(self):
        wallsets.save_shell(self.state, {})
        wallsets.shell_file(self.state).write_text("")
        wallsets.save_shell(self.state, {})
        self.assertEqual(list(self.state.rglob("*.broken*")), [])

    @unittest.skipIf(os.geteuid() == 0, "root reads everything")
    def test_an_unreadable_file_is_not_replaced(self):
        f = wallsets.shell_file(self.state)
        f.parent.mkdir(parents=True)
        f.write_text("{}")
        f.chmod(0)
        with self.assertRaises(OSError):
            wallsets.save_shell(self.state, {"dock": {}})
        self.assertEqual(f.stat().st_mode & 0o777, 0)


if __name__ == "__main__":
    unittest.main()
