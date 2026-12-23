import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.components
import qs.services

// Settings → Lock & Sleep: when and how the computer dims, starts the
// screen saver, locks, turns the displays off and sleeps (services/Idle.qml,
// LockSleepConfig), how it sleeps (suspend, hibernate, …), the power button
// and the lid, the battery, Keep Awake, and what happens during sleep. How the lock
// screen and the screen saver look lives under Appearance; the cards link
// there and back.
ColumnLayout {
    id: page
    spacing: 12

    readonly property var cfg: LockSleepConfig
    readonly property var everyday: EverydayConfig

    component Note: Text {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Theme.subtext
        font.family: Theme.fontUi
        font.pixelSize: 12
    }

    // ── Time helpers
    function fmt(secs) {
        if (!secs || secs <= 0)
            return "Never";
        if (secs < 60 || (secs < 180 && secs % 60))
            return `${secs} s`;
        if (secs < 3600)
            return `${Math.round(secs / 60)} min`;
        const h = secs / 3600;
        return Number.isInteger(h) ? `${h} h` : `${Math.floor(h)} h ${Math.round((secs % 3600) / 60)} min`;
    }

    readonly property var choices: ({
            dim: [30, 60, 120, 180, 300, 600, 900, 1800],
            screenSaver: [60, 120, 300, 600, 900, 1200, 1800, 2700, 3600],
            lock: [60, 120, 300, 600, 900, 1200, 1800, 3600, 7200],
            displayOffLocked: [15, 30, 60, 120, 300, 600],
            displayOff: [60, 120, 300, 600, 900, 1200, 1800, 3600, 7200],
            sleep: [600, 900, 1200, 1800, 2700, 3600, 7200, 10800]
        })

    function optionsFor(step, current) {
        const l = page.choices[step].slice();
        if (current > 0 && !l.includes(current))
            l.push(current);
        l.sort((a, b) => a - b);
        const first = step === "displayOffLocked" ? { value: -1, label: "As unlocked" } : { value: 0, label: "Never" };
        return [first].concat(l.map(s => ({ value: s, label: page.fmt(s) })));
    }

    readonly property var names: ({
            dim: "Dim",
            screenSaver: "Screen saver",
            lock: "Lock",
            displayOff: "Display off",
            displayOffLocked: "Display off when locked",
            sleep: "Sleep"
        })

    // The power sources with their own column: one on a desktop.
    readonly property var sources: Idle.hasBattery ? page.cfg.sources.filter(s => s !== "low" || page.cfg.battery.lowPercent > 0) : ["ac"]
    readonly property var sourceNames: ({
            ac: "On power",
            battery: "On battery",
            low: `Low (${page.cfg.battery.lowPercent}%)`
        })
    readonly property int columnWidth: 112

    // "Dim 2 min → Screen saver 5 min → Lock 6 min → …" for a power source.
    function timeline(power) {
        const on = page.cfg.steps.map(s => ({ step: s, secs: page.cfg.seconds(s, power) })).filter(x => x.secs > 0);
        on.sort((a, b) => a.secs - b.secs);
        return on.length === 0 ? "Nothing happens while idle" : on.map(x => `${page.names[x.step]} ${page.fmt(x.secs)}`).join("  →  ");
    }

    // A step that a lock or sleep before it makes pointless.
    function warning(step, power) {
        const secs = page.cfg.seconds(step, power);
        if (secs <= 0)
            return "";
        const lock = page.cfg.seconds("lock", power), off = page.cfg.seconds("displayOff", power), sleep = page.cfg.seconds("sleep", power);
        if ((step === "dim" || step === "screenSaver") && lock > 0 && lock < secs)
            return "Comes after the lock, so it won't be seen";
        if ((step === "dim" || step === "screenSaver") && off > 0 && off <= secs)
            return "Comes after the displays turn off";
        if (step !== "sleep" && sleep > 0 && sleep <= secs)
            return "Comes after sleep";
        return "";
    }

    // The columns' titles, over rows with a select per power source.
    component SourceHeader: RowLayout {
        visible: page.sources.length > 1
        Layout.fillWidth: true
        Item {
            Layout.fillWidth: true
        }
        Repeater {
            model: page.sources
            delegate: Text {
                required property string modelData
                Layout.preferredWidth: page.columnWidth
                horizontalAlignment: Text.AlignHCenter
                text: page.sourceNames[modelData] + (Idle.power === modelData ? " · now" : "")
                color: Theme.subtext
                font.family: Theme.fontUi
                font.pixelSize: 11
            }
        }
    }

    // One row per idle step: label, then a select per power source.
    component StepRow: SettingsRow {
        id: sr
        required property string step
        property string what
        readonly property string warn: page.sources.map(s => page.warning(step, s)).find(w => w !== "") ?? ""
        label: page.names[step]
        hint: warn || what
        hintColor: warn ? Theme.warn : Theme.subtext

        Repeater {
            model: page.sources
            delegate: SettingsSelect {
                required property string modelData
                readonly property int value: page.cfg.idle[sr.step][modelData] ?? 0
                implicitWidth: page.columnWidth
                options: page.optionsFor(sr.step, value)
                current: value
                onActivated: v => page.cfg.setSeconds(sr.step, modelData, v)
            }
        }
    }

    // What the power button, the lid or a critical battery does. Plain
    // suspend is its own choice only while Sleep means hibernate.
    readonly property var actionNames: ({
            ask: "Ask",
            sleep: "Sleep",
            suspend: "Suspend",
            hibernate: "Hibernate",
            lock: "Lock",
            displayOff: "Display off",
            displayToggle: "Display on/off",
            poweroff: "Shut down",
            nothing: "Nothing"
        })
    function actions(list, current) {
        const able = a => a === "hibernate" ? Idle.canDo("hibernate") : a === "suspend" ? page.cfg.sleepMode === "hibernate" : a !== "displayToggle";
        return list.filter(a => a === current || able(a)).map(a => ({ value: a, label: page.actionNames[a] }));
    }

    component ActionRow: SettingsRow {
        id: ar
        // LockSleepConfig's property: { ac, battery, low }.
        required property string what
        required property var choices
        Repeater {
            model: page.sources
            delegate: SettingsSelect {
                required property string modelData
                readonly property string value: page.cfg[ar.what][modelData] ?? "nothing"
                implicitWidth: page.columnWidth
                options: page.actions(ar.choices, value)
                current: value
                onActivated: v => page.cfg[ar.what] = Object.assign({}, page.cfg[ar.what], {
                        [modelData]: v
                    })
            }
        }
    }

    // ── When idle
    SettingsCard {
        objectName: "idle"

        PageHeader {
            title: "When idle"
            SettingsButton {
                text: "Screen saver look…"
                onClicked: Panels.openSettings("screensaver")
            }
            SettingsButton {
                text: "Preview"
                onClicked: Idle.previewSaver()
            }
        }
        Note {
            text: (page.sources.length > 1 ? page.sources.map(s => `${page.sourceNames[s]}: ${page.timeline(s)}`).join("\n") : page.timeline("ac")) + (KeepAwake.active ? `\nPaused now: Keep Awake (${KeepAwake.status.toLowerCase()}).` : "")
        }
        Note {
            visible: Idle.error !== ""
            color: Theme.warn
            text: Idle.error
        }

        SourceHeader {}

        StepRow {
            step: "dim"
            what: "Darken the screens first: a warning that moving the mouse cancels"
        }
        StepRow {
            step: "screenSaver"
            what: "Any key, click or mouse move ends it"
        }
        StepRow {
            step: "lock"
            what: "Ask for the password"
        }
        StepRow {
            step: "displayOff"
            what: "Power the monitors off; any input turns them back on"
        }
        StepRow {
            step: "displayOffLocked"
            what: "On the lock screen, unless Display off is Never"
        }
        StepRow {
            step: "sleep"
            what: "Using the sleep mode below"
        }
        Note {
            text: "Times count from the last key press or mouse move. A playing video, a call or Keep Awake holds every step (idle inhibitors)."
        }
    }

    // ── Lock
    SettingsCard {
        objectName: "lock"

        PageHeader {
            title: "Lock"
            SettingsButton {
                text: "Lock screen look…"
                onClicked: Panels.openSettings("lockscreen")
            }
            SettingsButton {
                text: "Lock now"
                icon: "󰌾"
                primary: true
                onClicked: LockState.requestLock()
            }
        }
        SettingsRow {
            label: "Lock after idle"
            hint: page.cfg.seconds("lock", Idle.power) > 0 ? `After ${page.fmt(page.cfg.seconds("lock", Idle.power))} (set under When idle)` : "Never on idle (set under When idle)"
        }
        SettingsRow {
            label: "Lock before sleep"
            hint: "The screen is locked as the computer suspends or hibernates"
            SettingsSwitch {
                checked: page.cfg.lock.beforeSleep
                onToggled: on => page.cfg.lock.beforeSleep = on
            }
        }
        SettingsRow {
            label: "Unlock without password for"
            hint: "Right after an idle lock, a key or a move unlocks"
            SettingsSelect {
                options: [0, 5, 10, 30, 60].concat([0, 5, 10, 30, 60].includes(page.cfg.lock.grace) ? [] : [page.cfg.lock.grace]).map(x => ({ value: x, label: x === 0 ? "No grace" : `${x} s` }))
                current: page.cfg.lock.grace
                onActivated: v => page.cfg.lock.grace = v
            }
        }
        SettingsRow {
            label: "Keyboard shortcut"
            hint: "Mod+Ctrl+Q, or Lock Screen in Spotlight and the Control Center"
        }
        SettingsRow {
            visible: Features.on("phone")
            label: "Lock when the phone leaves"
            hint: "Settings → Phone"
            SettingsButton {
                text: "Phone…"
                onClicked: Panels.openSettings("phone")
            }
        }
    }

    // ── Sleep
    SettingsCard {
        id: sleepCard
        objectName: "sleep"
        onVisibleChanged: if (visible) {
            Idle.probe();
            SystemInfo.refresh();
            btCard.refresh();
        }

        readonly property var modes: [
            { value: "suspend", label: "Suspend", hint: "Fast to wake; memory stays powered" },
            { value: "hibernate", label: "Hibernate", hint: "Saves memory to disk and powers off: no power used, slower to wake" },
            { value: "hybrid-sleep", label: "Hybrid sleep", hint: "Suspends, with memory also saved to disk in case the power goes" },
            { value: "suspend-then-hibernate", label: "Suspend, then hibernate", hint: "Suspends, then hibernates after a while (HibernateDelaySec in systemd's sleep.conf)" }
        ]
        readonly property var available: modes.filter(m => Idle.canDo(m.value) || m.value === Idle.sleepMode)
        readonly property var current: modes.find(m => m.value === Idle.sleepMode) ?? modes[0]

        PageHeader {
            title: "Sleep"
        }
        SettingsRow {
            label: "Sleep mode"
            hint: sleepCard.current.hint + (Idle.canDo(Idle.sleepMode) ? "" : " — this computer says it can't") + ". What Sleep means everywhere: on idle, in the menu and Spotlight, for the power button, the lid and a critical battery"
            hintColor: Idle.canDo(Idle.sleepMode) ? Theme.subtext : Theme.warn
            SettingsSelect {
                implicitWidth: 220
                options: sleepCard.available.map(m => ({ value: m.value, label: m.label }))
                current: page.cfg.sleepMode
                onActivated: v => page.cfg.sleepMode = v
            }
        }
        SettingsRow {
            visible: Idle.canDo("hibernate")
            label: "Hibernate in the menu"
            hint: "The system menu gets Hibernate under Sleep"
            SettingsSwitch {
                checked: page.cfg.showHibernate
                onToggled: on => page.cfg.showHibernate = on
            }
        }
        Note {
            visible: sleepCard.available.length < sleepCard.modes.length
            text: "Missing modes aren't available on this computer: hibernating needs swap at least as large as the memory in use, and no kernel lockdown (Secure Boot usually turns it on)."
        }
        Note {
            visible: SystemInfo.nvidia
            color: Theme.warn
            text: "NVIDIA graphics: suspend may not come back cleanly; hibernate is often safer."
        }

        // During sleep (the loft-sleep user service does the work).
        Item {
            id: btCard
            visible: false
            // `loft-sleep status`: { enabled, remembered, adapters: [{ path, powered }] }
            property var status: null
            property bool serviceActive: false
            readonly property var adapters: status?.adapters ?? []

            function refresh() {
                sleepStatus.running = true;
                sleepUnit.running = true;
            }
            Component.onCompleted: refresh()

            Process {
                id: sleepStatus
                command: ["loft-sleep", "status"]
                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            btCard.status = JSON.parse(text);
                        } catch (e) {
                            btCard.status = null;
                        }
                    }
                }
            }
            Process {
                id: sleepUnit
                command: ["systemctl", "--user", "is-active", "--quiet", "loft-sleep.service"]
                onExited: code => btCard.serviceActive = code === 0
            }
        }
        SettingsRow {
            label: "Turn Bluetooth off during sleep"
            hint: (btCard.serviceActive ? "" : "The loft-sleep service isn't running (programs.loft.sleepWatcher) · ") + (btCard.adapters.length === 0 ? "No Bluetooth adapter found" : btCard.adapters.map(a => `${a.path.replace(/^.*\//, "")}: ${a.powered ? "on" : "off"}`).join(" · ") + " — back on after the wake if it was on")
            hintColor: btCard.serviceActive ? Theme.subtext : Theme.warn
            SettingsSwitch {
                checked: page.everyday.sleep.bluetoothOff
                onToggled: on => page.everyday.sleep.bluetoothOff = on
            }
        }
    }

    // ── Power button and lid
    SettingsCard {
        objectName: "buttons"

        PageHeader {
            title: Idle.hasLid ? "Power button & lid" : "Power button"
        }
        SourceHeader {}
        ActionRow {
            label: "Pressing the power button"
            what: "powerButton"
            choices: ["ask", "sleep", "suspend", "hibernate", "lock", "displayOff", "displayToggle", "poweroff", "nothing"]
        }
        ActionRow {
            visible: Idle.hasLid
            label: "Closing the lid"
            what: "lid"
            choices: ["sleep", "suspend", "hibernate", "lock", "displayOff", "displayToggle", "poweroff", "ask", "nothing"]
        }
        SettingsRow {
            visible: Idle.hasLid
            label: "Also with an external display"
            hint: page.cfg.lidWithDisplay ? "Closing the lid does the same with a display connected" : "With a display connected, closing the lid does nothing"
            SettingsSwitch {
                checked: page.cfg.lidWithDisplay
                onToggled: on => page.cfg.lidWithDisplay = on
            }
        }
    }

    // ── Battery
    SettingsCard {
        id: batteryCard
        objectName: "battery"

        // The choices, and the current value when it isn't one of them.
        function percents(list, current, zero) {
            const l = list.includes(current) || current === 0 ? list.slice() : list.concat([current]).sort((a, b) => a - b);
            return (zero ? [{ value: 0, label: "Off" }] : []).concat(l.map(p => ({ value: p, label: `${p}%` })));
        }

        PageHeader {
            title: "Battery"
        }
        SettingsRow {
            visible: Idle.hasBattery
            label: "Low battery"
            hint: page.cfg.battery.lowPercent > 0 ? "A warning, and the low-battery choices above from there on" : "No warning, and no separate choices for a low battery"
            SettingsSelect {
                options: batteryCard.percents([5, 10, 15, 20, 25, 30], page.cfg.battery.lowPercent, true)
                current: page.cfg.battery.lowPercent
                onActivated: v => page.cfg.battery.lowPercent = v
            }
        }
        SettingsRow {
            visible: Idle.hasBattery
            label: "Critical battery"
            hint: page.cfg.battery.criticalAction === "nothing" ? "Only a warning" : "60 s after a warning you can cancel. Works even if the desktop shell isn't running"
            SettingsSelect {
                options: page.actions(["hibernate", "sleep", "suspend", "poweroff", "nothing"], page.cfg.battery.criticalAction)
                current: page.cfg.battery.criticalAction
                onActivated: v => page.cfg.battery.criticalAction = v
            }
            SettingsSelect {
                implicitWidth: 80
                options: batteryCard.percents([2, 3, 5, 7, 10], page.cfg.battery.criticalPercent, false)
                current: page.cfg.battery.criticalPercent
                onActivated: v => page.cfg.battery.criticalPercent = v
            }
        }
        SettingsRow {
            label: "Low battery in devices"
            hint: "Mouse, keyboard, headset and the like"
            SettingsSelect {
                options: batteryCard.percents([5, 10, 15, 20, 25], page.cfg.battery.devicePercent, true)
                current: page.cfg.battery.devicePercent
                onActivated: v => page.cfg.battery.devicePercent = v
            }
        }
    }

    // ── Keep Awake (moved from Everyday)
    SettingsCard {
        objectName: "keepawake"
        visible: Features.on("keepAwake")

        PageHeader {
            title: "Keep Awake"
        }
        Note {
            text: KeepAwake.kde ? (KWin.keepAwake.error ? `${KWin.keepAwake.error}. ` : "") + `Now: ${KeepAwake.status}. While awake, PowerDevil neither dims nor turns the displays off, Plasma's locker doesn't lock on idle and the system doesn't sleep on idle (a power-management inhibition). Closing the lid still does what is set above.` : (KeepAwake.inhibitError ? `systemd-logind refused the inhibitor (${KeepAwake.inhibitError}); idle is still inhibited through Wayland. ` : "") + `Now: ${KeepAwake.status}. While awake nothing above happens on idle (an idle inhibitor) and, with the option below, the system doesn't suspend (a systemd-logind inhibitor).`
        }
        SettingsRow {
            label: "The toggle keeps awake"
            hint: "Control Center / menu bar click; the menu has more durations"
            SettingsSegmented {
                options: [{ value: 0, label: "Until off" }, { value: 15, label: "15 min" }, { value: 60, label: "1 h" }, { value: 120, label: "2 h" }]
                current: page.everyday.keepAwake.defaultMinutes
                onActivated: v => page.everyday.keepAwake.defaultMinutes = v
            }
        }
        SettingsRow {
            // Under KWin, PowerDevil's inhibition always holds off idle sleep.
            visible: !KeepAwake.kde
            label: "Also block suspend"
            hint: "systemd-inhibit --what=idle:sleep while awake"
            SettingsSwitch {
                checked: page.everyday.keepAwake.blockSleep
                onToggled: on => page.everyday.keepAwake.blockSleep = on
            }
        }
        SettingsRow {
            visible: KeepAwake.hasBattery && !KeepAwake.kde
            label: "Stay awake with the lid closed"
            hint: "While awake, closing the lid doesn't suspend (logind handle-lid-switch inhibitor)"
            SettingsSwitch {
                checked: page.everyday.keepAwake.lidClosed
                onToggled: on => page.everyday.keepAwake.lidClosed = on
            }
        }
        SettingsRow {
            label: "While on power"
            hint: KeepAwake.hasBattery ? (KeepAwake.onAC ? "On power now" : "On battery now") : "No battery: always on power"
            SettingsSwitch {
                checked: page.everyday.keepAwake.onAC
                onToggled: on => page.everyday.keepAwake.onAC = on
            }
        }
        SettingsRow {
            label: "While an external display is connected"
            hint: KeepAwake.externalScreens.length > 0 ? `Connected: ${KeepAwake.externalScreens.map(s => s.name).join(", ")}` : "None connected (eDP / LVDS / DSI panels are internal)"
            SettingsSwitch {
                checked: page.everyday.keepAwake.externalDisplay
                onToggled: on => page.everyday.keepAwake.externalDisplay = on
            }
        }
        SettingsRow {
            label: "While these apps have a window open"
        }
        AppIdList {
            apps: Array.from(page.everyday.keepAwake.apps)
            emptyText: "No apps — e.g. a video player or a presentation app"
            onChanged: l => page.everyday.keepAwake.apps = l
        }
    }
}
