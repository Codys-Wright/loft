import QtQuick
import QtQuick.Layouts
import qs.services

// Settings → Input: keyboard (XKB layout, key repeat), mouse and touchpad.
// They write KDE's settings (KdeInput, docs/KWIN.md §4.12):
// layouts to kxkbrc, key repeat to kcminputrc, mouse and trackpad to each
// device through KWin, and only what the devices support is shown.
ColumnLayout {
    id: page
    spacing: 12

    // Pages stay loaded: read KDE's settings again each time this one shows
    // (a device plugged in, a change made in System Settings).
    onVisibleChanged: {
        if (visible)
            KdeInput.reload();
    }

    readonly property var flagLabels: ({
        "tap": "Tap to click",
        "drag": "Tap and drag",
        "dwt": "Disable while typing",
        "left-handed": "Left-handed",
        "middle-emulation": "Middle-click emulation"
    })

    readonly property var accelOptions: [
        { value: "adaptive", label: "Adaptive" },
        { value: "flat", label: "Flat" }
    ]

    // Keyboard
    SettingsCard {
        PageHeader {
            title: "Keyboard"
        }

        // KDE: kxkbrc, applied by KWin at once.
        SettingsRow {
            label: "Keyboard layout"
            hint: "XKB layouts, comma-separated (us,de) · KDE's keyboard setting"
            SettingsTextField {
                text: KdeInput.xkbLayout
                placeholder: "system default"
                onCommitted: t => KdeInput.setXkb("layout", t.trim())
            }
        }

        SettingsRow {
            label: "Layout variant"
            hint: "One per layout, comma-separated (,nodeadkeys)"
            SettingsTextField {
                text: KdeInput.xkbVariant
                placeholder: "none (e.g. dvorak)"
                onCommitted: t => KdeInput.setXkb("variant", t.trim())
            }
        }

        SettingsRow {
            label: "XKB options"
            SettingsTextField {
                text: KdeInput.xkbOptions
                placeholder: "none (e.g. caps:escape)"
                onCommitted: t => KdeInput.setXkb("options", t.trim())
            }
        }

        // KDE: kcminputrc, applied by KWin at once.
        SettingsRow {
            label: "Repeat delay"
            hint: "KDE's keyboard setting (kcminputrc)"
            SettingsSlider {
                from: 150
                to: 1000
                step: 10
                suffix: " ms"
                value: KdeInput.repeatDelay
                onCommitted: v => KdeInput.setRepeat(Math.round(v), KdeInput.repeatRate)
            }
        }

        SettingsRow {
            label: "Repeat rate"
            hint: "KDE's keyboard setting (kcminputrc)"
            SettingsSlider {
                from: 5
                to: 80
                step: 1
                suffix: " /s"
                value: KdeInput.repeatRate
                onCommitted: v => KdeInput.setRepeat(KdeInput.repeatDelay, Math.round(v))
            }
        }

        SettingsRow {
            visible: !KdeInput.libinput
            label: "Mouse and trackpad"
            hint: "KWin lists no mouse or trackpad it can configure here"
        }
    }

    // Mouse and touchpad share their controls.
    Repeater {
        model: [
            { id: "mouse", title: "Mouse", flags: ["left-handed", "middle-emulation"] },
            { id: "touchpad", title: "Trackpad", flags: ["tap", "drag", "dwt", "left-handed"] }
        ]

        delegate: SettingsCard {
            id: dev
            required property var modelData
            // Under KWin: when a device of this kind is there.
            visible: (KdeInput.section(modelData.id).supported ?? []).length > 0
            readonly property string prefix: `input.${modelData.id}.`
            function has(key) {
                return KdeInput.supports(dev.modelData.id, key);
            }

            PageHeader {
                title: dev.modelData.title
            }

            // KDE: the same settings on every device of this kind (KdeInput).
            SettingsRow {
                visible: dev.has("accel-speed")
                label: "Pointer speed"
                SettingsSlider {
                    from: -1
                    to: 1
                    step: 0.05
                    value: KdeInput.value(dev.modelData.id, "accel-speed") ?? 0
                    format: v => v === 0 ? "default" : (v > 0 ? "+" : "") + v.toFixed(2)
                    onCommitted: v => KdeInput.setDevice(dev.modelData.id, "accel-speed", Math.round(v * 100) / 100)
                }
            }

            SettingsRow {
                visible: dev.has("accel-profile")
                label: "Acceleration"
                SettingsSegmented {
                    options: page.accelOptions
                    current: KdeInput.value(dev.modelData.id, "accel-profile") ?? "adaptive"
                    onActivated: v => KdeInput.setDevice(dev.modelData.id, "accel-profile", v)
                }
            }

            SettingsRow {
                visible: dev.has("natural-scroll")
                label: "Natural scrolling"
                hint: "Content follows your fingers"
                SettingsSwitch {
                    checked: KdeInput.value(dev.modelData.id, "natural-scroll") ?? false
                    onToggled: on => KdeInput.setDevice(dev.modelData.id, "natural-scroll", on)
                }
            }

            SettingsRow {
                visible: dev.has("scroll-factor")
                label: "Scrolling speed"
                SettingsSlider {
                    from: 0.1
                    to: 3
                    step: 0.1
                    value: KdeInput.value(dev.modelData.id, "scroll-factor") ?? 1
                    format: v => Math.abs(v - 1) < 0.001 ? "default" : `${v.toFixed(1)}×`
                    onCommitted: v => KdeInput.setDevice(dev.modelData.id, "scroll-factor", Math.round(v * 10) / 10)
                }
            }

            Repeater {
                model: dev.modelData.flags
                delegate: SettingsRow {
                    id: kflag
                    required property string modelData
                    visible: dev.has(modelData)
                    label: page.flagLabels[modelData] ?? modelData
                    SettingsSwitch {
                        checked: KdeInput.value(dev.modelData.id, kflag.modelData) ?? false
                        onToggled: on => KdeInput.setDevice(dev.modelData.id, kflag.modelData, on)
                    }
                }
            }
        }
    }

    Text {
        Layout.fillWidth: true
        visible: text !== ""
        text: KdeInput.error
        color: Theme.urgent
        font.family: Theme.fontUi
        font.pixelSize: 11
        wrapMode: Text.Wrap
    }
}
