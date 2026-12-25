"""The guard that keeps test runs off the live desktop (nix/dev/live-guard.sh):
loft-dev and tests/e2e/run refuse to start, and start nothing, where a live bus
or display is in reach. Against sockets in a scratch dir."""

import os
import socket
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GUARD = ROOT / "nix/dev/live-guard.sh"
STUBS = ("bwrap", "sway", "kwin_wayland", "systemctl", "systemd-run", "dbus-run-session", "nix")


class LiveGuard(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir="/tmp")  # short: a socket path has 108 bytes
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.rt = self.dir / "rt"
        self.x11 = self.dir / "x11"
        self.bin = self.dir / "bin"
        for d in (self.rt, self.x11, self.bin):
            d.mkdir()
        self.called = self.dir / "called"
        for s in STUBS:
            (self.bin / s).write_text(f'#!/bin/sh\necho "{s} $*" >> "{self.called}"\n')
            (self.bin / s).chmod(0o755)
        # loft-dev as packaged, with this checkout's guard.
        self.dev = self.dir / "loft-dev"
        self.dev.write_text("set -euo pipefail\n" + (ROOT / "nix/dev/loft-dev.sh").read_text().replace("@LIVE_GUARD@", str(GUARD)))

    def sock(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        s = socket.socket(socket.AF_UNIX)
        self.addCleanup(s.close)
        s.bind(str(path))
        return str(path)

    def env(self, **extra):
        return {"PATH": f"{self.bin}:{os.environ['PATH']}", "HOME": str(self.dir), "XDG_RUNTIME_DIR": str(self.rt), **extra}

    def run_(self, *argv, **extra):
        return subprocess.run(["bash", *map(str, argv)], env=self.env(**extra), capture_output=True, text=True, timeout=30)

    def found(self, **extra):
        r = self.run_("-c", '. "$0"; live_sockets "$@"', GUARD, self.rt, self.dir / "sysbus", self.x11, **extra)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout.split()

    def test_nothing_in_reach(self):
        # What loft-safe leaves: a file where the socket was. And a session's own.
        (self.rt / "bus").touch()
        (self.rt / "wayland-0").symlink_to("/dev/null")
        self.sock(self.rt / "loft-dev-x/run/wayland-loft")
        self.assertEqual(self.found(), [])

    def test_every_live_socket_is_seen(self):
        for p in ("rt/bus", "rt/systemd/private", "rt/wayland-0", "rt/niri.wayland-1.7.sock", "sysbus", "x11/X0"):
            with self.subTest(p):
                path = self.sock(self.dir / p)
                self.assertEqual(self.found(), [path])
                os.unlink(path)

    def test_the_environment_counts_too(self):
        other = self.sock(self.dir / "other")
        self.assertEqual(self.found(DBUS_SESSION_BUS_ADDRESS=f"unix:path={other},guid=01"), [other])
        self.assertEqual(self.found(DBUS_SYSTEM_BUS_ADDRESS="unix:abstract=/x"), ["unix:abstract=/x"])
        self.assertEqual(self.found(WAYLAND_DISPLAY=other), [other])
        self.assertEqual(self.found(DISPLAY=":0"), ["DISPLAY=:0"])

    def refuses(self, *argv):
        bus = self.sock(self.rt / "bus")
        before = sorted(p for p in self.rt.rglob("*"))
        r = self.run_(*argv)
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn(bus, r.stderr)
        self.assertIn("loft-safe", r.stderr)
        self.assertFalse(self.called.exists(), "something was started")
        self.assertEqual(sorted(p for p in self.rt.rglob("*")), before)

    def test_loft_dev_refuses(self):
        self.refuses(self.dev, "--session", "t", ROOT)

    def test_e2e_refuses(self):
        self.refuses(ROOT / "tests/e2e/run", "settings")

    def test_loft_dev_goes_on_when_nothing_is_in_reach(self):
        clean = self.run_("-c", '. "$0"; refuse_live x', GUARD)
        if clean.returncode:
            self.skipTest("the live desktop is in reach here")
        r = self.run_(self.dev, "--session", "t", self.dir)
        self.assertIn("not a Loft checkout", r.stderr)

    def test_the_owners_settings_stay_out(self):
        # As in the packaged loft-dev: Nix's bash is built without compgen.
        r = self.run_("-c", 'enable -n compgen 2> /dev/null; set -euo pipefail; . "$0"; drop_owner_vars; env -0 | grep -zo "^X*LOFT_[^=]*" | tr "\\0" "\\n" | sort', GUARD,
                      LOFT_LIBRARY="/x", LOFT_SPOTIFY_DIR="/y", LOFT_DEV_KWIN="/z", XLOFT_A="1")
        self.assertEqual(r.stdout.split(), ["LOFT_DEV_KWIN", "XLOFT_A"], r.stderr)
        for f in ("nix/dev/loft-dev.sh", "tests/e2e/run"):
            self.assertRegex((ROOT / f).read_text(), r"(?m)^refuse_live .*\ndrop_owner_vars$", f)

    def test_the_home_is_read_only(self):
        bwrap = next((p for d in os.environ["PATH"].split(":") if (p := Path(d) / "bwrap").exists()), None)
        if not bwrap or subprocess.run([bwrap, "--dev-bind", "/", "/", "true"], capture_output=True).returncode:
            self.skipTest("no working bwrap here")
        home = self.dir / "home"
        (home / "art").mkdir(parents=True)
        (home / "lib").mkdir()
        r = self.run_("-c", 'b=$1; h=$2; . "$0"; keep_home_safe "$h" "$h/art"; '
                      '"$b" --dev-bind / / "${home_args[@]}" sh -c \'echo x > "$1/lib/f"; echo x > "$1/f"; echo x > "$1/art/f"\' _ "$h"', GUARD, bwrap, home)
        self.assertEqual([str(p.relative_to(home)) for p in home.rglob("f")], ["art/f"], r.stderr)
        self.assertIn('keep_home_safe "$HOME"', (ROOT / "nix/dev/loft-dev.sh").read_text())

    def test_the_harness_asks_no_systemd(self):
        for f in ("nix/dev/loft-dev.sh", "nix/dev/spotlight-timing.sh", "tests/e2e/lib.sh", "tests/e2e/run"):
            text = (ROOT / f).read_text()
            for word in ("systemctl", "systemd-run", "journalctl"):
                self.assertNotIn(word, text, f)

    def test_the_stand_in_reaches_no_systemd(self):
        stand_in = ROOT / "tests/e2e/stand-ins/systemd-run"
        r = self.run_(stand_in, "--user", "--scope", "echo", "hi")
        self.assertEqual((r.returncode, r.stdout), (0, "hi\n"), r.stderr)
        for args in (["--user", "--scope"], ["--user", "--scope", "--collect", "true"], ["--user", "true"], ["true"]):
            r = self.run_(stand_in, *args)
            self.assertEqual(r.returncode, 1, args)
            self.assertIn("not in a test session", r.stderr)


if __name__ == "__main__":
    unittest.main()
