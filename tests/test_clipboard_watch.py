"""The clipboard watcher's script (Clipboard.qml `watchScript`): what it stores
and what it tells the shell. Run: python3 -m unittest tests.test_clipboard_watch -v
"""

from __future__ import annotations

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# A history with one entry per line, as `cliphist list` prints it: newest first,
# and storing the same text again moves it to the top under a new id.
CLIPHIST = r"""#!/bin/sh
db="$FAKE/history"; touch "$db"
case "$*" in
list) cat "$db" ;;
*store)
  text="$(cat)"; [ -n "$text" ] || exit 0
  n=$(($(cat "$FAKE/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$FAKE/n"
  { printf '%s\t%s\n' "$n" "$text"; grep -v "	$text\$" "$db"; } >"$db.new"
  mv "$db.new" "$db" ;;
esac
"""


def script() -> str:
    qml = (ROOT / "src/services/Clipboard.qml").read_text()
    found = re.search(r"watchScript: `\n(.*?)`", qml, re.S)
    assert found
    return found[1].replace("\\$", "$").replace("\\\\", "\\")


class Watch(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        for name, body in {"cliphist": CLIPHIST, "wl-paste": '#!/bin/sh\necho "$TYPES"\n'}.items():
            (self.dir / name).write_text(body)
            (self.dir / name).chmod(0o755)

    def change(self, text: str, state: str = "data", types: str = "text/plain", record: str = "1") -> str:
        env = {
            "PATH": f"{self.dir}:{os.environ['PATH']}",
            "FAKE": str(self.dir),
            "TYPES": types,
            "CLIPBOARD_STATE": state,
        }
        done = subprocess.run(
            ["sh", "-c", script(), "sh", record, "50"], input=text, env=env, capture_output=True, text=True, check=True
        )
        return done.stdout.strip()

    def history(self) -> list[str]:
        db = self.dir / "history"
        return [line.split("\t")[1] for line in db.read_text().splitlines()] if db.exists() else []

    def test_a_copy_is_stored_and_its_entry_named(self):
        self.assertEqual(self.change("one"), "data 1")
        self.assertEqual(self.change("two"), "data 2")
        self.assertEqual(self.change("one"), "data 3")
        self.assertEqual(self.history(), ["one", "two"])

    def test_the_lock_screens_placeholder_is_not_a_copy(self):
        self.change("one")
        self.assertEqual(self.change("empty", types="text/plain\nx-kde-lockscreen"), "locked")
        self.assertEqual(self.history(), ["one"])

    def test_the_word_empty_can_be_copied(self):
        self.assertEqual(self.change("empty"), "data 1")

    def test_what_is_not_stored_names_no_entry(self):
        self.change("one")
        self.assertEqual(self.change("hunter2", state="sensitive"), "sensitive")
        self.assertEqual(self.change("", state="clear"), "clear")
        self.assertEqual(self.change(""), "data")
        self.assertEqual(self.change("two", record="0"), "data")
        self.assertEqual(self.history(), ["one"])


if __name__ == "__main__":
    unittest.main()
