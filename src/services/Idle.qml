pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.UPower

// When idle (Settings → Lock & Sleep, LockSleepConfig): dim, screen saver,
// lock, displays off, sleep; how the computer sleeps; and the critical
// battery action.
//
// Each has one owner. The screen saver is Loft's: a Wayland idle
// notification here. The rest is Plasma's (kscreenlocker in KWin,
// PowerDevil): the shell writes the chosen values into kscreenlockerrc /
// powerdevilrc at start and on every change (`loft idle apply`,
// cli/loft/kdeidle.py), and both reload live. Loft's unit gives KDE's own
// values back when it stops (`loft idle revert`, docs/KWIN.md §4.20). The
// power button and the lid are PowerDevil's alone; Loft doesn't set them.
Singleton {
    id: root

    readonly property bool kde: Compositor.backend === "kwin"
    // The lock's grace and lock before sleep; the times are LockSleepConfig's.
    readonly property var cfg: Settings.idle
    readonly property var times: LockSleepConfig

    // `loft idle status --json`: { settings, kde, matches, applied }
    property var status: null
    property string error: ""
    readonly property var effective: status?.settings ?? null
    readonly property var kdeValues: status?.kde ?? null
    readonly property var kdeBatteryValues: status?.kdeBattery ?? null
    readonly property bool matches: status?.matches ?? false

    // What the shell passes: the times on power, with those on battery for
    // PowerDevil's battery profiles. The locker has no profiles, so its time
    // is the current power source's. -1 / "" = KDE's own setting applies.
    readonly property string given: JSON.stringify({
        lockAfter: after("lock"),
        dimAfter: times.idle.dim.ac,
        screenOffAfter: times.seconds("displayOff", "ac"),
        suspendAfter: times.seconds("sleep", "ac"),
        battery: {
            dimAfter: times.idle.dim.battery,
            screenOffAfter: times.seconds("displayOff", "battery"),
            suspendAfter: times.seconds("sleep", "battery")
        },
        sleepMode: times.sleepMode,
        criticalAction: times.battery.criticalAction,
        criticalPercent: times.battery.criticalPercent,
        lockGrace: cfg.lockGrace,
        lockOnResume: cfg.lockOnResume
    })
    onGivenChanged: schedule()
    onKdeChanged: schedule()
    Component.onCompleted: schedule()

    function schedule() {
        if (kde)
            debounce.restart();
        else
            refresh();
    }

    function refresh() {
        if (statusProc.running)
            return;
        statusProc.command = ["loft", "idle", "status", "--json", "--settings", given];
        statusProc.running = true;
    }

    // Settings.idle mirrors the times, so `loft idle` without --settings
    // (the CLI) sees them too.
    function mirror() {
        const now = {
            lockAfter: after("lock"),
            screenOffAfter: times.seconds("displayOff", "ac"),
            suspendAfter: times.seconds("sleep", "ac")
        };
        for (const k in now)
            if (cfg[k] !== now[k])
                cfg[k] = now[k];
    }

    function set(key, value) {
        cfg[key] = value;
    }

    // "5 min", "30 s", "1 h 30 min", "Never".
    function format(seconds) {
        if (!(seconds > 0))
            return "Never";
        if (seconds < 60)
            return `${seconds} s`;
        const m = Math.round(seconds / 60);
        if (m < 60)
            return `${m} min`;
        return m % 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m / 60} h`;
    }

    Timer {
        id: debounce
        interval: 400
        onTriggered: {
            if (applyProc.running) {
                restart();
                return;
            }
            root.mirror();
            root.error = "";
            applyProc.command = ["loft", "idle", "apply", "--settings", root.given];
            applyProc.running = true;
        }
    }

    Process {
        id: applyProc
        stdout: SplitParser {
            onRead: line => {
                if (/not running|not told/.test(line))
                    console.warn(`Idle: ${line}`);
            }
        }
        stderr: StdioCollector {
            id: applyErr
        }
        onExited: code => {
            if (code !== 0) {
                root.error = applyErr.text.trim().split("\n").pop() || `loft idle apply failed (${code})`;
                console.warn(`Idle: ${root.error}`);
            }
            root.refresh();
        }
    }

    Process {
        id: statusProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.status = JSON.parse(text);
                } catch (e) {
                    root.status = null;
                }
            }
        }
    }

    // ── Power source ─────────────────────────────────────────────────────
    readonly property var batteryDevice: UPower.displayDevice
    readonly property bool hasBattery: batteryDevice !== null && batteryDevice.ready && batteryDevice.isLaptopBattery
    readonly property bool onBattery: hasBattery && UPower.onBattery
    readonly property string power: onBattery ? "battery" : "ac"

    // Seconds for a step on the current power source (0 = never).
    function after(step) {
        return times.seconds(step, power);
    }

    // ── What applies where Settings leaves it to KDE ─────────────────────
    readonly property string sleepMode: times.sleepMode || (kdeValues?.sleepMode ?? "suspend")
    readonly property string criticalAction: times.battery.criticalAction || (kdeValues?.criticalAction ?? (canDo("hibernate") ? "hibernate" : canDo("suspend") ? "sleep" : "none"))
    readonly property int criticalPercent: times.battery.criticalPercent > 0 ? times.battery.criticalPercent : (kdeValues?.criticalPercent ?? 5)
    function dimAfter(source) {
        const own = times.idle.dim[source] ?? -1;
        return own >= 0 ? own : ((source === "battery" ? kdeBatteryValues : kdeValues)?.dimAfter ?? 0);
    }

    // ── The screen saver ─────────────────────────────────────────────────
    // An IdleMonitor enabled while its timeout is still the default 0
    // reports idle at once (VideoWallpapers.qml), and a running one keeps the
    // timeout it started with: arm it a moment after start and after every
    // new time. Idle inhibitors (Keep Awake, a playing video) hold it.
    readonly property real saverAfter: after("screenSaver")
    property bool armed: false
    onSaverAfterChanged: {
        armed = false;
        arm.interval = 50;
        arm.restart();
    }
    Timer {
        id: arm
        interval: 1500
        running: true
        onTriggered: root.armed = true
    }
    IdleMonitor {
        id: saverStep
        enabled: root.armed && root.saverAfter > 0
        respectInhibitors: true
        timeout: Math.max(1, root.saverAfter)
    }

    // Shown while its time is reached or a preview runs; any input ends both
    // (ScreenSaver.qml ends the preview).
    property bool previewing: false
    readonly property bool saverOn: ((saverStep.enabled && saverStep.isIdle) || previewing) && !LockState.locked

    function previewSaver() {
        previewing = true;
    }
    function endPreview() {
        previewing = false;
    }

    // ── Sleep, by hand (the system menu, Spotlight) ──────────────────────
    // `mode`: a systemctl verb, or none for the chosen sleep mode. Test
    // sessions never sleep the real machine.
    function sleepNow(mode) {
        const verb = mode || sleepMode;
        if (Quickshell.env("LOFT_DEV") === "1") {
            console.log(`Idle: would run systemctl ${verb}; skipped in a dev session`);
            return;
        }
        Quickshell.execDetached(["systemctl", verb]);
    }

    // logind's Can* answers: "yes", "no", "challenge", "na".
    property var can: ({})
    function canDo(mode) {
        const v = can[{
            "suspend": "CanSuspend",
            "hibernate": "CanHibernate",
            "hybrid-sleep": "CanHybridSleep",
            "suspend-then-hibernate": "CanSuspendThenHibernate"
        }[mode]];
        // Unknown until the probe answers: don't hide anything.
        return v === undefined || v === "yes" || v === "challenge";
    }
    function probe() {
        canProbe.running = true;
    }
    Process {
        id: canProbe
        running: true
        // One "Name value" line each; busctl prints `s "yes"`.
        command: ["sh", "-c", `
            for c in CanSuspend CanHibernate CanHybridSleep CanSuspendThenHibernate; do
                printf '%s %s\\n' "$c" "$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager $c 2>/dev/null)"
            done
        `]
        stdout: StdioCollector {
            onStreamFinished: {
                const can = {};
                for (const line of text.split("\n")) {
                    const m = line.match(/^(\w+) s "([^"]*)"/);
                    if (m)
                        can[m[1]] = m[2];
                }
                root.can = can;
            }
        }
    }

    // qs ipc call idle status | saver | sleep | hibernate
    IpcHandler {
        target: "idle"

        function status(): string {
            return JSON.stringify({
                power: root.power,
                saver: root.saverOn,
                sleepMode: root.sleepMode,
                criticalAction: root.criticalAction,
                criticalPercent: root.criticalPercent,
                matches: root.matches,
                given: JSON.parse(root.given)
            });
        }
        function saver(): void {
            root.previewSaver();
        }
        function sleep(): void {
            root.sleepNow();
        }
        function hibernate(): void {
            root.sleepNow("hibernate");
        }
    }
}
