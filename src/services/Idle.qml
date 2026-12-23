pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.UPower

// Loft's power and idle policy (Settings → Lock & Sleep, LockSleepConfig)
// at work: dim, screen saver, lock, displays off, sleep, the power button, the
// lid, and a low or critical battery.
//
// Each has one executor. The screen saver is the shell's: a Wayland idle
// notification here. kscreenlocker (in KWin) locks and PowerDevil does all
// the rest, so it still happens when the shell crashes. The shell writes the
// whole policy into kscreenlockerrc / powerdevilrc at start, on every change
// and when something else changes those files (`loft idle apply`,
// cli/loft/kdeidle.py), and both reload live. Loft's unit gives KDE's own
// values back when it stops (docs/KWIN.md §4.20).
Singleton {
    id: root

    readonly property bool kde: Compositor.backend === "kwin"
    readonly property var times: LockSleepConfig

    property string applyError: ""
    readonly property string error: times.error || applyError

    // What the shell passes: the policy as it is now (not yet on disk).
    readonly property string given: JSON.stringify({
        idle: {
            dim: times.idle.dim,
            lock: times.idle.lock,
            displayOff: times.idle.displayOff,
            displayOffLocked: times.idle.displayOffLocked,
            sleep: times.idle.sleep
        },
        lock: {
            grace: times.lock.grace,
            beforeSleep: times.lock.beforeSleep
        },
        sleepMode: times.sleepMode,
        powerButton: times.powerButton,
        lid: times.lid,
        lidWithDisplay: times.lidWithDisplay,
        battery: {
            lowPercent: times.battery.lowPercent,
            criticalPercent: times.battery.criticalPercent,
            criticalAction: times.battery.criticalAction,
            devicePercent: times.battery.devicePercent
        }
    })
    // The locker has no power profiles: its time changes with the source.
    readonly property string power: !onBattery ? "ac" : batteryPct <= times.battery.lowPercent ? "low" : "battery"
    readonly property string lockKey: `${times.ready} ${after("lock")}`
    onLockKeyChanged: schedule()
    onGivenChanged: schedule()
    onKdeChanged: schedule()
    Component.onCompleted: schedule()

    function schedule() {
        if (kde && times.ready)
            debounce.restart();
    }

    // Loft's values are the ones that count: when System Settings or
    // anything else writes these files, `apply` puts them back. (Our own
    // writes land here too; that apply finds nothing to do.)
    readonly property string configDir: Quickshell.env("XDG_CONFIG_HOME") || `${Quickshell.env("HOME")}/.config`
    property bool applied: false
    component Watched: FileView {
        required property string name
        path: root.applied ? `${root.configDir}/${name}` : ""
        watchChanges: true
        printErrors: false
        onFileChanged: {
            reload();
            root.schedule();
        }
    }
    Watched {
        name: "kscreenlockerrc"
    }
    Watched {
        name: "powerdevilrc"
    }

    Timer {
        id: debounce
        interval: 400
        onTriggered: {
            if (applyProc.running) {
                restart();
                return;
            }
            root.applyError = "";
            applyProc.command = ["loft", "idle", "apply", "--settings", root.given, "--power", root.power];
            applyProc.running = true;
        }
    }

    Process {
        id: applyProc
        stdout: SplitParser {
            onRead: line => {
                if (/not running|not told|was changed/.test(line))
                    console.warn(`Idle: ${line}`);
            }
        }
        stderr: StdioCollector {
            id: applyErr
        }
        onExited: code => {
            if (code !== 0) {
                root.applyError = applyErr.text.trim().split("\n").pop() || `loft idle apply failed (${code})`;
                console.warn(`Idle: ${root.applyError}`);
            }
            root.applied = true;
        }
    }

    // ── Power source ─────────────────────────────────────────────────────
    readonly property var batteryDevice: UPower.displayDevice
    readonly property bool hasBattery: batteryDevice !== null && batteryDevice.ready && batteryDevice.isLaptopBattery
    readonly property bool onBattery: hasBattery && UPower.onBattery
    readonly property real batteryPct: !hasBattery ? 100 : batteryDevice.percentage > 1 ? batteryDevice.percentage : batteryDevice.percentage * 100

    // Seconds for a step on the current power source (0 = never).
    function after(step) {
        return times.seconds(step, power);
    }

    readonly property string sleepMode: times.sleepMode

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
    property bool hasLid: false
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
            printf 'Lid %s\\n' "$(busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower LidIsPresent 2>/dev/null)"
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
                root.hasLid = /^Lid b true$/m.test(text);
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
                hasLid: root.hasLid,
                ready: times.ready,
                error: root.error,
                policy: JSON.parse(root.given)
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
