"""Loft's idle settings in KDE's kscreenlockerrc / powerdevilrc (cli/loft/kdeidle.py)."""

from __future__ import annotations

import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from loft import kdeidle


class Idle(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.cfg = self.tmp / "config"
        self.state = self.tmp / "state"
        self.cfg.mkdir()
        p = mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(self.cfg), "LOFT_IDLE_NO_NOTIFY": "1"})
        p.start()
        self.addCleanup(p.stop)

    def file(self, name: str) -> Path:
        return self.cfg / name

    def test_layers(self):
        self.assertEqual(kdeidle.settings(self.state), kdeidle.DEFAULTS)
        (self.cfg / "loft").mkdir()
        (self.cfg / "loft" / "idle.json").write_text(json.dumps({"lockAfter": 120, "screenOffAfter": None}))
        s = kdeidle.settings(self.state)
        self.assertEqual((s["lockAfter"], s["screenOffAfter"]), (120, 0))
        # Settings' -1 = not set here; the shell's own values win.
        (self.state / "overrides").mkdir(parents=True)
        (self.state / "overrides" / "shell.json").write_text(json.dumps({"idle": {"lockAfter": -1, "screenOffAfter": 900}}))
        s = kdeidle.settings(self.state)
        self.assertEqual((s["lockAfter"], s["screenOffAfter"]), (120, 900))
        s = kdeidle.settings(self.state, {"lockAfter": 30, "suspendAfter": 0, "lockOnResume": False, "lockGrace": -1})
        self.assertEqual((s["lockAfter"], s["suspendAfter"], s["lockOnResume"], s["lockGrace"]), (30, 0, False, 5))

    def test_wanted(self):
        w = kdeidle.wanted({"lockAfter": 30, "screenOffAfter": 0, "suspendAfter": 1800, "lockOnResume": True, "lockGrace": 0})
        lock = {(g, k): v for g, k, v in w["kscreenlockerrc"]}
        self.assertEqual(lock[("Daemon", "Timeout")], "0.5")
        self.assertEqual(lock[("Daemon", "Autolock")], "true")
        self.assertEqual(lock[("Daemon", "LockGrace")], "0")
        power = {(g, k): v for g, k, v in w["powerdevilrc"]}
        for p in kdeidle.PROFILES:
            self.assertEqual(power[(f"{p}][Display", "TurnOffDisplayWhenIdle")], "false")
            self.assertNotIn((f"{p}][Display", "TurnOffDisplayIdleTimeoutSec"), power)
            self.assertEqual(power[(f"{p}][SuspendAndShutdown", "AutoSuspendAction")], "1")
            self.assertEqual(power[(f"{p}][SuspendAndShutdown", "AutoSuspendIdleTimeoutSec")], "1800")
        never = kdeidle.wanted(dict(kdeidle.DEFAULTS, lockAfter=0))
        self.assertNotIn(("Daemon", "Timeout", "5"), never["kscreenlockerrc"])
        self.assertIn(("Daemon", "Autolock", "false"), never["kscreenlockerrc"])

    def test_apply_and_revert(self):
        lock_before = "[Daemon]\nTimeout=15\nLockGrace=30\n\n[Greeter]\nTheme=x\n"
        power_before = "[AC][Display]\nTurnOffDisplayIdleTimeoutSec=1200\n\n[General]\nkeep=1\n"
        self.file("kscreenlockerrc").write_text(lock_before)
        self.file("powerdevilrc").write_text(power_before)
        kdeidle.apply(self.state, {"lockAfter": 60, "screenOffAfter": 120, "suspendAfter": 0})
        st = kdeidle.status(self.state, {"lockAfter": 60, "screenOffAfter": 120, "suspendAfter": 0})
        self.assertTrue(st["matches"], st)
        self.assertTrue(st["applied"])
        self.assertEqual(st["kde"]["lockAfter"], 60)
        self.assertIn("[LowBattery][SuspendAndShutdown]\nAutoSuspendAction=0", self.file("powerdevilrc").read_text())
        # A second apply keeps the first record's originals.
        kdeidle.apply(self.state, {"lockAfter": 90})
        self.assertEqual(kdeidle.kde_values()["lockAfter"], 90)
        rec = kdeidle.read_record(self.state)
        self.assertEqual(rec["kscreenlockerrc"]["Daemon\x1fTimeout"], {"prev": "15", "ours": "1.5"})
        kdeidle.revert(self.state)
        self.assertEqual(self.file("kscreenlockerrc").read_text(), lock_before)
        self.assertEqual(self.file("powerdevilrc").read_text(), power_before)
        self.assertEqual(kdeidle.read_record(self.state), {})

    def test_revert_keeps_a_change_made_meanwhile(self):
        kdeidle.apply(self.state)
        text = self.file("kscreenlockerrc").read_text().replace("Timeout=5", "Timeout=20")
        self.file("kscreenlockerrc").write_text(text)
        kdeidle.revert(self.state)
        after = self.file("kscreenlockerrc").read_text()
        self.assertIn("Timeout=20", after)
        self.assertNotIn("LockGrace", after)
        self.assertFalse(self.file("powerdevilrc").read_text().strip())

    def test_revert_without_record(self):
        self.assertEqual(kdeidle.revert(self.state), [])
        self.assertFalse(self.file("kscreenlockerrc").exists())

    def power(self, group: str, key: str) -> str | None:
        return kdeidle.ini_get(self.file("powerdevilrc").read_text(), group, key)

    def test_sleep_mode_reaches_idle_sleep(self):
        for mode, action, sleep_mode in (("suspend", "1", "1"), ("hybrid-sleep", "1", "2"),
                                         ("suspend-then-hibernate", "1", "3"), ("hibernate", "2", None)):
            with self.subTest(mode):
                given = {"suspendAfter": 900, "sleepMode": mode}
                kdeidle.apply(self.state, given)
                for p in kdeidle.PROFILES:
                    self.assertEqual(self.power(f"{p}][SuspendAndShutdown", "AutoSuspendAction"), action)
                    self.assertEqual(self.power(f"{p}][SuspendAndShutdown", "SleepMode"), sleep_mode)
                st = kdeidle.status(self.state, given)
                self.assertEqual(st["kde"]["sleepMode"], mode)
                self.assertTrue(st["matches"])
        # Never sleeping on idle: no action, whatever the mode.
        kdeidle.apply(self.state, {"suspendAfter": 0, "sleepMode": "hibernate"})
        self.assertEqual(self.power("AC][SuspendAndShutdown", "AutoSuspendAction"), "0")

    def test_kde_keeps_what_was_not_chosen(self):
        before = ("[AC][Display]\nDimDisplayIdleTimeoutSec=90\n\n[AC][SuspendAndShutdown]\nPowerButtonAction=8\nLidAction=32\nSleepMode=3\n\n"
                  "[BatteryManagement]\nBatteryCriticalAction=8\nBatteryCriticalLevel=7\n")
        self.file("powerdevilrc").write_text(before)
        # What the shell passes while nothing is chosen.
        unset = {"suspendAfter": 900, "dimAfter": -1, "sleepMode": "", "criticalAction": "", "criticalPercent": -1,
                 "battery": {"dimAfter": -1, "suspendAfter": 600}}
        kdeidle.apply(self.state, unset)
        kde = kdeidle.status(self.state, unset)["kde"]
        self.assertEqual((kde["dimAfter"], kde["sleepMode"], kde["criticalAction"], kde["criticalPercent"]),
                         (90, "suspend-then-hibernate", "poweroff", 7))
        written = {slot for keys in kdeidle.read_record(self.state).values() for slot in keys}
        for key in ("SleepMode", "DimDisplay", "BatteryCritical", "PowerButton", "Lid"):
            self.assertFalse([s for s in written if key in s], key)
        # Chosen, then given back to KDE without a revert.
        kdeidle.apply(self.state, unset | {"dimAfter": 0, "sleepMode": "hybrid-sleep", "criticalAction": "sleep", "criticalPercent": 3})
        self.assertEqual(self.power("BatteryManagement", "BatteryCriticalAction"), "1")
        self.assertEqual(self.power("BatteryManagement", "BatteryCriticalLevel"), "3")
        self.assertEqual(self.power("AC][Display", "DimDisplayWhenIdle"), "false")
        self.assertEqual(self.power("AC][Display", "DimDisplayIdleTimeoutSec"), "90")
        kdeidle.apply(self.state, unset)
        self.assertEqual(self.power("BatteryManagement", "BatteryCriticalAction"), "8")
        self.assertEqual(self.power("BatteryManagement", "BatteryCriticalLevel"), "7")
        self.assertEqual(self.power("AC][SuspendAndShutdown", "SleepMode"), "3")
        self.assertIsNone(self.power("Battery][SuspendAndShutdown", "SleepMode"))
        self.assertIsNone(self.power("AC][Display", "DimDisplayWhenIdle"))
        kdeidle.revert(self.state)
        self.assertEqual(self.file("powerdevilrc").read_text(), before)

    def test_giving_back_keeps_a_change_made_in_kde(self):
        kdeidle.apply(self.state, {"criticalAction": "sleep"})
        text = self.file("powerdevilrc").read_text().replace("BatteryCriticalAction=1", "BatteryCriticalAction=8")
        self.file("powerdevilrc").write_text(text)
        kdeidle.apply(self.state, {})
        self.assertEqual(self.power("BatteryManagement", "BatteryCriticalAction"), "8")

    def test_battery_profiles(self):
        kdeidle.apply(self.state, {"screenOffAfter": 1200, "suspendAfter": 0, "dimAfter": 600, "sleepMode": "hibernate",
                                   "battery": {"screenOffAfter": 120, "suspendAfter": 600, "dimAfter": 60}})
        self.assertEqual(self.power("AC][Display", "TurnOffDisplayIdleTimeoutSec"), "1200")
        self.assertEqual(self.power("AC][Display", "DimDisplayIdleTimeoutSec"), "600")
        self.assertEqual(self.power("AC][SuspendAndShutdown", "AutoSuspendAction"), "0")
        for p in ("Battery", "LowBattery"):
            self.assertEqual(self.power(f"{p}][Display", "TurnOffDisplayIdleTimeoutSec"), "120")
            self.assertEqual(self.power(f"{p}][Display", "DimDisplayIdleTimeoutSec"), "60")
            self.assertEqual(self.power(f"{p}][SuspendAndShutdown", "AutoSuspendAction"), "2")
        self.assertEqual(kdeidle.kde_values("Battery")["suspendAfter"], 600)

    def test_junk_is_not_written(self):
        s = kdeidle.settings(self.state, {"sleepMode": "reboot", "criticalAction": 2, "criticalPercent": True, "battery": 5})
        self.assertEqual(s, kdeidle.DEFAULTS)

    def test_the_record_is_written_first(self):
        self.file("powerdevilrc").write_text("[BatteryManagement]\nBatteryCriticalAction=8\n")
        before = {n: kdeidle._read(self.file(n)) for n in kdeidle.FILES}
        write = kdeidle._write

        def dies(path, text):
            if path.name in kdeidle.FILES:
                raise OSError("disk full")
            write(path, text)

        with mock.patch.object(kdeidle, "_write", dies), self.assertRaises(OSError):
            kdeidle.apply(self.state, {"criticalAction": "none"})
        kdeidle.revert(self.state)
        self.assertEqual({n: kdeidle._read(self.file(n)) for n in kdeidle.FILES}, before)


if __name__ == "__main__":
    unittest.main()
