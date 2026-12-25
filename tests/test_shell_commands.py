"""Every `loft …` command the shell runs exists in the CLI (catches a command
removed from cli/loft while a button in src/ still calls it)."""

import argparse
import re
import unittest
from pathlib import Path

from loft import cli

SRC = Path(__file__).resolve().parents[1] / "src"
# ["loft", "group", "sub", …]: the literal words up to the first computed one.
ARGV = re.compile(r'\[\s*"loft"((?:\s*,\s*"[^"$]*")+)')
WORD = re.compile(r'"([^"]*)"')


def subcommands(p: argparse.ArgumentParser) -> dict[str, argparse.ArgumentParser]:
    return next((a.choices for a in p._actions if isinstance(a, argparse._SubParsersAction)), {})


def missing(words: list[str]) -> str | None:
    """The first word that isn't a subcommand where the CLI wants one."""
    p = cli.parser()
    for w in words:
        subs = subcommands(p)
        if not subs or w.startswith("-"):
            return None
        if w not in subs:
            return w
        p = subs[w]
    return None


class ShellCommands(unittest.TestCase):
    def test_every_command_exists(self):
        if not SRC.is_dir():
            self.skipTest("no src/ in this tree")
        found = 0
        for f in sorted(SRC.rglob("*.qml")):
            for m in ARGV.finditer(f.read_text()):
                words = WORD.findall(m.group(1))
                found += 1
                with self.subTest(file=f.name, command=" ".join(words)):
                    self.assertIsNone(missing(words))
        self.assertGreater(found, 30)

    def test_a_removed_command_is_caught(self):
        self.assertEqual(missing(["capture", "panorama", "--out"]), "panorama")
        self.assertIsNone(missing(["capture", "zoom", "auto"]))


if __name__ == "__main__":
    unittest.main()
