import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services

// Settings → Lock Screen: which design locks the screen with this theme.
// "From <theme>": the built-in design, the theme's own designs and curated
// ones; "Matching vibes": every other installed pack's, closest colors
// first. Thumbnails are the pack's preview image when it ships one, else a
// static card in the design's colors over its backdrop. Choices are per
// theme (Vibes); "Preview" shows the current one without locking. A theme's
// design is used only once "Use themes' own designs" is on: it's code from the
// theme, run where the password is checked. When the screen locks (idle, sleep)
// is in Lock & Sleep ("Timing…").
ColumnLayout {
    id: page
    spacing: 12

    // A theme's design is chosen, but Loft's own is what locks.
    readonly property bool heldBack: Vibes.lockDesign !== null && !Settings.lock.themeDesigns

    readonly property string currentName: {
        if (Vibes.chosenLock === "builtin" || (Vibes.chosenLock === "" && Vibes.defaultLock === ""))
            return "Loft (built-in)";
        const path = Vibes.chosenLock || Vibes.defaultLock;
        const l = Vibes.locks.find(x => x.path === path);
        return l ? `${l.name} · ${l.source_pack}` : path.split("/").pop();
    }

    component LockThumb: VibeThumb {
        id: lt
        required property var modelData
        image: modelData.preview ?? ""
        title: modelData.name
        subtitle: (modelData.origin === "curated" ? "Curated · " : "") + modelData.source_pack + (modelData.format === "qylock" ? " · qylock" : "")
        isDefault: modelData.path === Vibes.defaultLock
        selected: Vibes.isCurrentLock(modelData.path)
        badge: Vibes.lockErrorDesign === (modelData.main || modelData.path + "/Main.qml") && Vibes.lockError !== "" ? "fails to load" : ""
        onClicked: Vibes.chooseLock(modelData.origin === "own" && modelData.path === Vibes.defaultLock ? "" : modelData.path)

        LockPreviewCard {
            visible: !lt.modelData.preview
            colors: lt.modelData.palette ?? {}
            background: lt.modelData.background ?? ""
        }
    }

    SettingsCard {
        PageHeader {
            title: "Lock Screen"
            SettingsButton {
                text: "Timing…"
                onClicked: Panels.openSettings("locksleep", "lock")
            }
            SettingsButton {
                text: "Use theme default"
                enabled: Vibes.chosenLock !== ""
                onClicked: Vibes.chooseLock("")
            }
            SettingsButton {
                text: "Preview"
                icon: "󰈈"
                primary: true
                onClicked: Vibes.previewLock()
            }
        }

        SettingsRow {
            label: "Design for " + Vibes.theme
            hint: page.currentName + (page.heldBack ? "  ·  shown in the preview only; Loft’s own locks until themes’ designs are allowed" : "")
        }

        SettingsRow {
            label: "Use themes’ own designs"
            hint: "A theme’s design is code that runs where your password is typed, and it could unlock the screen. Turn this on only for themes you trust"
            SettingsSwitch {
                checked: Settings.lock.themeDesigns
                onToggled: on => Settings.lock.themeDesigns = on
            }
        }

        Text {
            visible: Vibes.lockError !== ""
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            text: `${Vibes.lockErrorDesign.split("/").slice(-3).join("/")} wasn’t used the last time the screen locked; Loft’s own design was: ${Vibes.lockError}`
            color: Theme.warn
            font.family: Theme.fontUi
            font.pixelSize: 11
        }
    }

    SettingsCard {
        PageHeader {
            title: "From " + Vibes.theme
        }

        Flow {
            Layout.fillWidth: true
            spacing: 10

            VibeThumb {
                title: "Loft"
                subtitle: "built-in · follows the theme"
                isDefault: Vibes.defaultLock === ""
                selected: Vibes.isCurrentLock("builtin")
                onClicked: Vibes.chooseLock(Vibes.defaultLock === "" ? "" : "builtin")

                LockPreviewCard {
                    frosted: true
                    colors: ({ bg: Theme.bg, surface: Theme.surface, text: Theme.text, accent: Theme.accent })
                    background: Vibes.wallpaperFor("")
                }
            }

            Repeater {
                model: Vibes.themeLocks
                delegate: LockThumb {}
            }
        }
    }

    SettingsCard {
        PageHeader {
            title: "Matching vibes"
        }

        Text {
            Layout.fillWidth: true
            text: Vibes.matchingLocks.length === 0 ? (Vibes.loading ? "Ranking…" : "No other lock designs installed (qylock: and cozytile: packs bring them).") : "Lock designs of other installed themes, closest colors first"
            color: Theme.subtext
            font.family: Theme.fontUi
            font.pixelSize: 11
        }

        Flow {
            Layout.fillWidth: true
            spacing: 10

            Repeater {
                model: Vibes.matchingLocks
                delegate: LockThumb {
                    score: modelData.score ?? -1
                }
            }
        }
    }
}
