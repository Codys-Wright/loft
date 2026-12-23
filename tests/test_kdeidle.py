"""Loft's power and idle policy in KDE's kscreenlockerrc / powerdevilrc (cli/loft/kdeidle.py)."""

from __future__ import annotations

import copy
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from loft import kdeidle
from loft.kdeidle import each

LAPTOP = {"suspend": True, "hibernate": True, "vm": False}
NEVER = each(0)
# A KDE someone configured, unlike Loft's defaults in every value.
KDE_LOCK = "[Daemon]\nTimeout=15\nLockGrace=30\nLockOnResume=false\n\n[Greeter]\nTheme=x\n"
KDE_POWER = """[AC][Display]
DimDisplayIdleTimeoutSec=90
TurnOffDisplayIdleTimeoutSec=-1
TurnOffDisplayWhenIdle=false

[AC][Performance]
PowerProfile=performance

[AC][SuspendAndShutdown]
AutoSuspendAction=1
AutoSuspendIdleTimeoutSec=3600
InhibitLidActionWhenExternalMonitorPresent=false
LidAction=32
PowerButtonAction=8
SleepMode=3

[Battery][SuspendAndShutdown]
AutoSuspendAction=0
LidAction=2

[LowBattery][Display]
DimDisplayWhenIdle=false

[BatteryManagement]
BatteryCriticalAction=8
BatteryCriticalLevel=7
BatteryLowLevel=20
PeripheralBatteryLowLevel=15
"""


class Idle(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.cfg = self.tmp / "config"
        self.state = self.tmp / "state"
        self.cfg.mkdir()
        p = mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(self.cfg), "XDG_CONFIG_DIRS": str(self.tmp / "xdg"),
                                         "LOFT_IDLE_NO_NOTIFY": "1"})
        p.start()
        self.addCleanup(p.stop)
        os.environ.pop("SERVICE_RESULT", None)

    def file(self, name: str) -> Path:
        return self.cfg / name

    def configure_kde(self):
        self.file("kscreenlockerrc").write_text(KDE_LOCK)
        self.file("powerdevilrc").write_text(KDE_POWER)

    def power(self, group: str, key: str) -> str | None:
        return kdeidle.ini_get(self.file("powerdevilrc").read_text(), group, key)

    def shell_json(self, doc: dict):
        path = kdeidle.shell_overrides(self.state)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(doc))

    def imported(self, caps=LAPTOP, **kw) -> dict:
        self.assertTrue(kdeidle.import_policy(self.state, caps=caps, **kw))
        return kdeidle.policy(self.state)

    def with_(self, **changes) -> dict:
        """The current policy with some top-level parts changed."""
        pol = copy.deepcopy(kdeidle.policy(self.state))
        for k, v in changes.items():
            pol[k] = {**pol[k], **v} if isinstance(pol[k], dict) else v
        return pol

    # ── the first run ───────────────────────────────────────────────────────

    def test_an_unconfigured_kde_gives_the_defaults(self):
        self.assertEqual(self.imported(), kdeidle.DEFAULTS)

    def test_defaults_follow_the_computer(self):
        pol = kdeidle.kde_policy({"suspend": True, "hibernate": False, "vm": False})
        self.assertEqual(pol["battery"]["criticalAction"], "sleep")
        pol = kdeidle.kde_policy({"suspend": False, "hibernate": False, "vm": False})
        self.assertEqual((pol["battery"]["criticalAction"], pol["lid"], pol["idle"]["sleep"]), ("nothing", each("displayOff"), NEVER))
        pol = kdeidle.kde_policy(LAPTOP | {"vm": True})
        self.assertEqual((pol["lid"], pol["idle"]["sleep"]), (each("nothing"), NEVER))

    def test_import_takes_over_what_kde_does(self):
        self.configure_kde()
        self.assertEqual(self.imported(), {
            "idle": {
                "dim": each(90, 120, 0),
                "lock": each(900),
                "displayOff": each(0, 300, 120),
                "displayOffLocked": each(60),
                "sleep": each(3600, 0, 300),
            },
            "lock": {"grace": 30, "beforeSleep": False},
            "sleepMode": "suspend-then-hibernate",
            "powerButton": each("poweroff", "ask", "ask"),
            "lid": each("lock", "hibernate", "sleep"),
            "lidWithDisplay": True,
            "battery": {"lowPercent": 20, "criticalPercent": 7, "criticalAction": "poweroff", "devicePercent": 15},
        })

    def test_import_changes_nothing_kde_does(self):
        self.configure_kde()
        before = kdeidle.kde_policy(LAPTOP)
        kdeidle.apply(self.state, self.imported())
        self.assertEqual(kdeidle.kde_policy(LAPTOP), before)
        # What Loft has no setting for is as it was.
        self.assertEqual(self.power("AC][Performance", "PowerProfile"), "performance")

    def test_hibernating_on_idle_leaves_the_lid_suspending(self):
        self.file("powerdevilrc").write_text("[AC][SuspendAndShutdown]\nAutoSuspendAction=2\n")
        pol = self.imported()
        self.assertEqual((pol["sleepMode"], pol["lid"]["ac"], pol["battery"]["criticalAction"]), ("hibernate", "suspend", "hibernate"))
        kdeidle.apply(self.state)
        self.assertEqual(self.power("AC][SuspendAndShutdown", "AutoSuspendAction"), "2")
        self.assertEqual(self.power("AC][SuspendAndShutdown", "LidAction"), "1")

    def test_import_reads_the_systems_files_too(self):
        (self.tmp / "xdg").mkdir()
        (self.tmp / "xdg" / "powerdevilrc").write_text("[BatteryManagement]\nBatteryCriticalLevel=8\nBatteryLowLevel=12\n")
        self.file("powerdevilrc").write_text("[BatteryManagement]\nBatteryLowLevel=25\n")
        battery = self.imported()["battery"]
        self.assertEqual((battery["criticalPercent"], battery["lowPercent"]), (8, 25))

    def test_import_after_an_earlier_loft(self):
        # Loft applied 5 / 10 min / never where nothing was chosen, and put
        # KDE's values back when it stopped: those aren't what was in effect.
        self.configure_kde()
        self.shell_json({"idle": {"lockAfter": 120, "screenOffAfter": -1, "suspendAfter": -1, "lockGrace": 10, "lockOnResume": True},
                         "system": {"batteryThreshold": 25}})
        pol = self.imported(upgraded=True)
        self.assertEqual((pol["idle"]["lock"], pol["idle"]["displayOff"], pol["idle"]["sleep"]), (each(120), each(600), NEVER))
        self.assertEqual(pol["lock"], {"grace": 10, "beforeSleep": True})
        # The rest was KDE's all along.
        self.assertEqual((pol["idle"]["dim"], pol["battery"]["criticalAction"]), (each(90, 120, 0), "poweroff"))
        self.assertEqual(pol["battery"]["lowPercent"], 25)

    def test_import_layers(self):
        (self.cfg / "loft").mkdir()
        kdeidle.nix_file().write_text(json.dumps({"lockAfter": 240, "screenOffAfter": None}))
        self.shell_json({"idle": {"lockAfter": -1, "suspendAfter": 1800}, "system": {"batteryThreshold": 15}})
        pol = self.imported()
        self.assertEqual((pol["idle"]["lock"], pol["idle"]["displayOff"], pol["idle"]["sleep"]), (each(240), NEVER, each(1800)))
        self.assertEqual(pol["battery"]["lowPercent"], 10)

    def test_import_completes_a_partial_file_once(self):
        path = kdeidle.policy_file(self.state)
        path.parent.mkdir(parents=True)
        path.write_text(json.dumps({"idle": {"dim": {"ac": -1, "battery": -1}, "lock": {"ac": 60, "battery": 30}, "screenSaver": {"ac": 240}},
                                    "sleepMode": "", "showHibernate": False, "screenSaver": {"style": "black"}, "lid": {"docked": "system"}}))
        pol = self.imported()
        self.assertEqual((pol["idle"]["dim"], pol["idle"]["lock"]), (each(300, 120, 60), each(60, 30, 30)))
        doc = json.loads(path.read_text())
        self.assertEqual((doc["idle"]["screenSaver"], doc["screenSaver"], doc["showHibernate"]), ({"ac": 240}, {"style": "black"}, False))
        # Loft's from now on: KDE is never read again.
        self.configure_kde()
        self.assertFalse(kdeidle.import_policy(self.state, caps=LAPTOP))
        self.assertEqual(kdeidle.policy(self.state), pol)

    def test_junk_falls_back(self):
        junk = {"idle": {"dim": 5, "sleep": {"ac": True, "battery": "x", "low": -3}}, "sleepMode": "reboot", "lid": {"ac": 2},
                "powerButton": {"ac": "halt"}, "battery": {"criticalPercent": 0, "criticalAction": "lock"}, "lock": [1]}
        self.assertEqual(kdeidle.normalise(junk), kdeidle.DEFAULTS)

    # ── what KDE's files get ────────────────────────────────────────────────

    def test_everything_is_written(self):
        """No key is left to KDE's defaults, which differ by computer."""
        self.imported()
        kdeidle.apply(self.state)
        for p in kdeidle.PROFILES.values():
            for group, key in (("Display", "DimDisplayWhenIdle"), ("Display", "TurnOffDisplayWhenIdle"),
                               ("Display", "TurnOffDisplayIdleTimeoutWhenLockedSec"), ("SuspendAndShutdown", "AutoSuspendAction"),
                               ("SuspendAndShutdown", "SleepMode"), ("SuspendAndShutdown", "PowerButtonAction"),
                               ("SuspendAndShutdown", "LidAction"), ("SuspendAndShutdown", "InhibitLidActionWhenExternalMonitorPresent")):
                self.assertIsNotNone(self.power(f"{p}][{group}", key), (p, key))
        for key in ("BatteryLowLevel", "BatteryCriticalLevel", "BatteryCriticalAction", "PeripheralBatteryLowLevel"):
            self.assertIsNotNone(self.power("BatteryManagement", key), key)
        self.assertTrue(kdeidle.status(self.state)["matches"])

    def test_sleep_mode_is_what_sleep_means_everywhere(self):
        self.imported()
        for mode, action, sleep_mode in (("suspend", "1", "1"), ("hybrid-sleep", "1", "2"),
                                         ("suspend-then-hibernate", "1", "3"), ("hibernate", "2", "1")):
            with self.subTest(mode):
                kdeidle.apply(self.state, self.with_(sleepMode=mode, powerButton=each("sleep"), battery={"criticalAction": "sleep"}))
                for p in kdeidle.PROFILES.values():
                    group = f"{p}][SuspendAndShutdown"
                    self.assertEqual([self.power(group, k) for k in ("AutoSuspendAction", "PowerButtonAction", "LidAction", "SleepMode")],
                                     [action, action, action, sleep_mode])
                self.assertEqual(self.power("BatteryManagement", "BatteryCriticalAction"), action)

    def test_actions(self):
        self.imported()
        kdeidle.apply(self.state, self.with_(powerButton=each("displayOff", "lock", "nothing"), lid=each("poweroff", "ask", "hibernate"),
                                             lidWithDisplay=True))
        got = [(self.power(f"{p}][SuspendAndShutdown", "PowerButtonAction"), self.power(f"{p}][SuspendAndShutdown", "LidAction"))
               for p in kdeidle.PROFILES.values()]
        self.assertEqual(got, [("64", "8"), ("32", "16"), ("0", "2")])
        self.assertEqual(self.power("AC][SuspendAndShutdown", "InhibitLidActionWhenExternalMonitorPresent"), "false")

    def test_the_lock_follows_the_power_source(self):
        self.imported()
        pol = self.with_(idle={"lock": each(600, 30, 0)})
        for source, timeout, on in (("ac", "10", "true"), ("battery", "0.5", "true"), ("low", None, "false")):
            kdeidle.apply(self.state, pol, source)
            text = self.file("kscreenlockerrc").read_text()
            self.assertEqual((kdeidle.ini_get(text, "Daemon", "Timeout"), kdeidle.ini_get(text, "Daemon", "Autolock")), (timeout, on))

    # ── drift, crash, restore ───────────────────────────────────────────────

    def test_drift_is_undone_and_the_original_still_comes_back(self):
        self.configure_kde()
        self.imported()
        kdeidle.apply(self.state)
        text = self.file("powerdevilrc").read_text().replace("BatteryCriticalAction=8", "BatteryCriticalAction=0").replace("LidAction=32\n", "")
        self.file("powerdevilrc").write_text(text)
        self.assertEqual(set(kdeidle.status(self.state)["differs"]),
                         {"BatteryManagement/BatteryCriticalAction", "AC][SuspendAndShutdown/LidAction"})
        notes = kdeidle.apply(self.state)
        self.assertTrue(any("BatteryCriticalAction was changed to 0" in n for n in notes), notes)
        self.assertTrue(kdeidle.status(self.state)["matches"])
        # Nothing left to do: the shell's watch on the files settles.
        self.assertEqual(kdeidle.apply(self.state), [])
        kdeidle.revert(self.state)
        self.assertEqual(self.power("BatteryManagement", "BatteryCriticalAction"), "8")
        self.assertEqual(self.power("AC][SuspendAndShutdown", "LidAction"), "32")

    def test_restore(self):
        self.configure_kde()
        self.imported()
        kdeidle.apply(self.state)
        kdeidle.apply(self.state, self.with_(idle={"dim": NEVER, "sleep": each(60), "lock": NEVER}, sleepMode="hibernate",
                                             lid=each("nothing"), battery={"criticalPercent": 3, "criticalAction": "nothing"}))
        self.assertNotEqual(self.file("powerdevilrc").read_text(), KDE_POWER)
        kdeidle.revert(self.state)
        self.assertEqual(self.file("kscreenlockerrc").read_text(), KDE_LOCK)
        self.assertEqual(self.file("powerdevilrc").read_text(), KDE_POWER)
        self.assertEqual(kdeidle.read_record(self.state), {})
        # Loft's own choices stay for the next time.
        self.assertTrue(kdeidle.policy_file(self.state).exists())

    def test_restore_where_nothing_was_set(self):
        self.imported()
        kdeidle.apply(self.state)
        kdeidle.revert(self.state)
        for name in kdeidle.FILES:
            self.assertFalse(self.file(name).read_text().strip())

    def test_revert_keeps_a_change_made_after_loft(self):
        self.imported()
        kdeidle.apply(self.state)
        text = self.file("kscreenlockerrc").read_text().replace("Timeout=5", "Timeout=20")
        self.file("kscreenlockerrc").write_text(text)
        kdeidle.revert(self.state)
        after = self.file("kscreenlockerrc").read_text()
        self.assertIn("Timeout=20", after)
        self.assertNotIn("LockGrace", after)

    def test_revert_without_record(self):
        self.assertEqual(kdeidle.revert(self.state), [])
        self.assertFalse(self.file("kscreenlockerrc").exists())

    def test_a_crash_keeps_the_policy_and_a_stop_restores(self):
        self.configure_kde()
        self.imported()
        kdeidle.apply(self.state, self.with_(battery={"criticalAction": "hibernate", "criticalPercent": 9}))
        for result in ("exit-code", "signal", "core-dump", "watchdog"):
            with mock.patch.dict(os.environ, {"SERVICE_RESULT": result}):
                kdeidle.stop(self.state)
            self.assertEqual(self.power("BatteryManagement", "BatteryCriticalLevel"), "9", result)
        with mock.patch.dict(os.environ, {"SERVICE_RESULT": "success"}):
            kdeidle.stop(self.state)
        self.assertEqual(self.file("powerdevilrc").read_text(), KDE_POWER)

    def test_the_record_is_written_first(self):
        self.configure_kde()
        self.imported()
        write = kdeidle._write

        def dies(path, text):
            if path.name in kdeidle.FILES:
                raise OSError("disk full")
            write(path, text)

        with mock.patch.object(kdeidle, "_write", dies), self.assertRaises(OSError):
            kdeidle.apply(self.state, self.with_(battery={"criticalAction": "nothing"}))
        kdeidle.revert(self.state)
        self.assertEqual(self.file("powerdevilrc").read_text(), KDE_POWER)

    def test_an_earlier_lofts_record_still_restores(self):
        """Upgrading while the old version's values are in the files."""
        self.file("powerdevilrc").write_text("[AC][SuspendAndShutdown]\nAutoSuspendAction=0\n")
        self.state.mkdir()
        (self.state / kdeidle.RECORD).write_text(json.dumps(
            {"powerdevilrc": {"AC][SuspendAndShutdown\x1fAutoSuspendAction": {"prev": "1", "ours": "0"}}}))
        self.imported(upgraded=True)
        kdeidle.apply(self.state)
        self.assertEqual(self.power("AC][SuspendAndShutdown", "AutoSuspendAction"), "0")
        kdeidle.revert(self.state)
        self.assertEqual(self.file("powerdevilrc").read_text(), "[AC][SuspendAndShutdown]\nAutoSuspendAction=1\n")


if __name__ == "__main__":
    unittest.main()
