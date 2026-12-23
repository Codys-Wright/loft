import QtQuick
import QtQuick.Layouts
import qs.components
import qs.services

// Settings → Spaces (docs/SPACES.md §6.4, docs/KWIN.md §4.2): the user's KDE
// Activities, in the order of their KDE "Switch to activity" keys (⌘N).
//
// New Activity, the name (click to rename), the icon, the arrows (which move
// the ⌘ keys) and Remove… change the Activity in KDE itself
// (Spaces.editActivity → loft-kwin). Each can have Loft settings: a library
// document linked to it (an existing one, new ones, or the current windows
// with Save This Activity's Apps), edited (SpaceEditor), unlinked or removed
// here. Linking only writes the document; the Activity isn't touched. A
// linked card lists which of its apps go to which display (`space specs`,
// Spaces.appsBySpace). Close Apps… closes the space's apps after naming the
// windows it would close.
ColumnLayout {
    id: page
    spacing: 12

    // The space whose editor is open.
    property string selected: ""
    // "" | "activity" | "capture": the form open in the header.
    property string form: ""
    property string formName: ""
    property string formIcon: ""
    property string formError: ""

    onVisibleChanged: if (visible)
        Spaces.reload()

    // Display name of a role's display, for the app lines.
    function displayOf(name) {
        return name ? where(name) : "no display (skipped)";
    }

    // "MPG491CX OLED (center)" for an output connector.
    function where(output) {
        const s = Displays.screens.find(x => x.name === output);
        return s ? DockData.displayLabel(s) : output;
    }

    function openForm(kind) {
        form = form === kind ? "" : kind;
        formName = "";
        formIcon = kind === "capture" ? "󰍹" : "activities";
        formError = "";
    }

    function finish(r) {
        if (r.ok) {
            form = "";
            formError = "";
            selected = r.id ?? "";
        } else {
            formError = r.error ?? "That didn't work";
        }
    }

    function submit() {
        const name = formName.trim();
        if (form === "activity") {
            if (name === "") {
                formError = "Give the Activity a name";
                return;
            }
            Spaces.editActivity({ op: "create", name: name, icon: formIcon }, r => {
                if (r.ok) {
                    form = "";
                    formError = "";
                } else {
                    formError = r.error ?? "That didn't work";
                }
            });
        } else if (form === "capture") {
            // Named like the current Activity unless given a name.
            const current = Compositor.activityList.find(a => a.id === Compositor.currentActivity)?.name;
            Spaces.capture(name || current || "Activity", formIcon, finish);
        }
    }

    SettingsCard {
        PageHeader {
            title: "Spaces"

            SettingsButton {
                text: "Switcher"
                icon: "󰕰"
                onClicked: Spaces.toggleSwitcher("")
            }
        }

        Text {
            Layout.fillWidth: true
            text: "Your spaces are your KDE Activities: each switches every display at once. Make, rename, re-icon, reorder and remove them here; Plasma sees the same Activities. Their order is their ⌘ numbers (KDE's “Switch to activity” shortcuts), so moving one moves its key. ⌘⇧N moves the focused window to one, ⌃← → switch the virtual desktops inside it (⌃⇧← → take the window along), ⌃⌘S opens the switcher. Loft adds a dock, menu bar, Focus, wallpapers or apps to an Activity only when you give it Loft settings here."
            color: Theme.subtext
            font.family: Theme.fontUi
            font.pixelSize: 12
            wrapMode: Text.Wrap
        }

        Flow {
            Layout.fillWidth: true
            spacing: 8
            SettingsButton {
                text: "New Activity"
                icon: "󰐕"
                primary: page.form === "activity"
                onClicked: page.openForm("activity")
            }
            SettingsButton {
                text: "Save This Activity's Apps"
                icon: "󰍹"
                primary: page.form === "capture"
                onClicked: page.openForm("capture")
            }
        }

        // ── The open form ────────────────────────────────────────────────
        ColumnLayout {
            Layout.fillWidth: true
            visible: page.form !== ""
            spacing: 10

            Text {
                Layout.fillWidth: true
                visible: page.form === "activity"
                text: `A new KDE Activity, on the first free ⌘ number${Spaces.spaces.filter(s => s.position !== null && s.position !== undefined).length >= 10 ? " (all ten are taken: it gets none)" : ""}. It starts empty, with no Loft settings.`
                color: Theme.subtext
                font.family: Theme.fontUi
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }

            Text {
                Layout.fillWidth: true
                visible: page.form === "capture"
                text: "The windows of the current Activity become its Loft settings' apps, on the display role each one is on (left to right). Nothing moves, and the Activity itself isn't changed. Open (or its first activation in a session) starts the ones that aren't running."
                color: Theme.subtext
                font.family: Theme.fontUi
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }

            SettingsRow {
                label: "Name"
                SettingsTextField {
                    implicitWidth: 240
                    text: page.formName
                    placeholder: page.form === "capture" ? "the Activity's name" : "e.g. Writing"
                    onEdited: t => page.formName = t
                    onCommitted: t => page.formName = t
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 16
                Text {
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: 6
                    text: "Icon"
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                }
                SpaceIconPicker {
                    Layout.fillWidth: true
                    visible: page.form !== "activity"
                    current: page.formIcon
                    onPicked: icon => page.formIcon = icon
                }
                ActivityIconPicker {
                    Layout.fillWidth: true
                    visible: page.form === "activity"
                    current: page.formIcon
                    onPicked: icon => page.formIcon = icon
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: page.formError
                    color: Theme.warn
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }
                SettingsButton {
                    text: "Cancel"
                    onClicked: page.form = ""
                }
                SettingsButton {
                    text: page.form === "capture" ? "Capture" : "Create"
                    primary: true
                    enabled: !Spaces.writing && !Spaces.activityBusy
                    onClicked: page.submit()
                }
            }
        }

        Text {
            Layout.fillWidth: true
            text: `Loft settings are JSON files in ${Spaces.libraryDir || "(no library: LOFT_LIBRARY is off)"}; the Activities themselves are KDE's.`
            color: Theme.subtext
            font.family: Theme.fontUi
            font.pixelSize: 11
            wrapMode: Text.Wrap
        }

        Repeater {
            model: Spaces.problems.concat(Spaces.editError && page.form === "" ? [Spaces.editError] : []).concat(Spaces.lastError ? [Spaces.lastError] : []).concat(Spaces.activityError && page.form === "" ? [Spaces.activityError] : [])
            delegate: Text {
                required property var modelData
                Layout.fillWidth: true
                text: `⚠ ${modelData}`
                color: Theme.warn
                font.family: Theme.fontUi
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }
        }
    }

    Text {
        Layout.fillWidth: true
        visible: Spaces.loaded && Spaces.spaces.length === 0
        horizontalAlignment: Text.AlignHCenter
        text: `No KDE Activities${Compositor.impl.activitiesError ? ": " + Compositor.impl.activitiesError : " (is kactivitymanagerd running?)"}`
        color: Theme.subtext
        font.family: Theme.fontUi
        font.pixelSize: 13
    }

    Repeater {
        model: Spaces.spaces

        delegate: SettingsCard {
            id: card
            required property var modelData
            required property int index
            readonly property bool isActive: modelData.id === Spaces.activeId
            readonly property bool editing: page.selected === modelData.id
            // The apps of a linked Activity by role, from `space specs`:
            // [{ role, display, apps: "KWrite, Konsole" }], main first.
            readonly property var appLines: {
                const r = Spaces.appsBySpace[modelData.id];
                if (!modelData.linked || !r)
                    return [];
                const by = {};
                for (const a of r.apps ?? []) {
                    const k = a.role || "main";
                    by[k] = by[k] ?? { role: k, display: a.display ?? "", apps: [] };
                    by[k].apps.push(a.app);
                }
                return Object.values(by).sort((a, b) => (a.role === "main" ? -1 : b.role === "main" ? 1 : a.role.localeCompare(b.role))).map(l => ({ role: l.role, display: l.display, apps: l.apps.join(", ") }));
            }
            readonly property var appNotes: modelData.linked ? (Spaces.appsBySpace[modelData.id]?.notes ?? []) : []
            // KWin: "" | "rename" | "icon" | "remove" (asking first).
            property string managing: ""
            readonly property var ownWindows: Spaces.ownWindows(modelData.activity)
            readonly property var neighbour: {
                const i = card.index;
                return Spaces.spaces[i + 1] ?? Spaces.spaces[i - 1] ?? null;
            }
            readonly property var rulesNaming: Object.entries(WindowRules.rules ?? {}).filter(([a, r]) => Spaces.sameName(r["open-on-activity"], card.modelData.name)).map(([a]) => a)
            function rename(t) {
                const name = t.trim();
                card.managing = "";
                if (name !== "" && name !== card.modelData.name)
                    Spaces.editActivity({ op: "rename", activity: card.modelData.activity, name: name });
            }
            // Close Apps…: "" | "asking" (the dry run) | "confirm".
            property string closing: ""
            property var closeWindows: []
            Connections {
                target: Spaces
                function onCloseReport(r) {
                    if (r.space !== card.modelData.id)
                        return;
                    if (r.dryRun && card.closing === "asking") {
                        card.closeWindows = r.windows ?? [];
                        card.closing = "confirm";
                    } else if (!r.dryRun) {
                        card.closing = "";
                    }
                }
            }
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                // Move up / down in ⌘N order (the Activities' keys move).
                ColumnLayout {
                    spacing: 0
                    Repeater {
                        model: [{ glyph: "󰅃", delta: -1 }, { glyph: "󰅀", delta: 1 }]
                        delegate: Icon {
                            id: arrowIcon
                            required property var modelData
                            readonly property bool can: modelData.delta < 0 ? card.index > 0 : card.index < Spaces.spaces.length - 1
                            text: modelData.glyph
                            size: 13
                            color: can ? (arrow.containsMouse ? Theme.accent : Theme.subtext) : Theme.withAlpha(Theme.subtext, 0.3)
                            MouseArea {
                                id: arrow
                                anchors.fill: parent
                                anchors.margins: -3
                                hoverEnabled: true
                                enabled: arrowIcon.can && !Spaces.writing && !Spaces.activityBusy
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Spaces.move(card.modelData.id, arrowIcon.modelData.delta)
                            }
                        }
                    }
                }

                IconBadge {
                    icon: card.modelData.icon || "󰕰"
                    badge: Spaces.badgeFor(card.modelData)
                    size: 30
                    // Click for the Activity's KDE icon.
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: card.managing = card.managing === "icon" ? "" : "icon"
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    RowLayout {
                        spacing: 8
                        Text {
                            visible: card.managing !== "rename"
                            text: card.modelData.name
                            color: nameHover.containsMouse ? Theme.accent : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            // Click to rename the Activity.
                            MouseArea {
                                id: nameHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.IBeamCursor
                                onClicked: card.managing = "rename"
                            }
                        }
                        SettingsTextField {
                            id: nameField
                            visible: card.managing === "rename"
                            implicitWidth: 200
                            text: card.modelData.name
                            onCommitted: t => card.rename(t)
                            onVisibleChanged: if (visible)
                                focusInput()
                            Keys.onEscapePressed: card.managing = ""
                        }
                        Rectangle {
                            visible: card.isActive
                            implicitWidth: activeLabel.implicitWidth + 12
                            implicitHeight: 18
                            radius: 9
                            color: Theme.withAlpha(Theme.accent, 0.22)
                            Text {
                                id: activeLabel
                                anchors.centerIn: parent
                                text: "Active"
                                color: Theme.accent
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: [card.modelData.key ? card.modelData.key.replace("Meta+", "⌘") : "no KDE shortcut", card.modelData.linked ? `Loft settings: ${card.modelData.id}` : "no Loft settings"].join("  ·  ")
                        color: Theme.subtext
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }

                SettingsButton {
                    visible: card.modelData.linked
                    text: card.editing ? "Done" : "Edit"
                    onClicked: page.selected = card.editing ? "" : card.modelData.id
                }
                // A plain Activity: give it Loft settings, new or one
                // of the library's that no Activity has yet.
                SettingsSelect {
                    visible: !card.modelData.linked
                    implicitWidth: 170
                    placeholder: "Add Loft Settings…"
                    current: null
                    enabled: !Spaces.writing
                    options: [{ value: "", label: "New settings" }].concat(Spaces.library.filter(d => !d.archived && !Spaces.all.some(x => x.linked && x.id === d.id)).map(d => ({ value: d.id, label: `Use “${d.name}”` })))
                    onActivated: v => {
                        const act = card.modelData.activity;
                        const done = r => {
                            if (r.ok)
                                page.selected = r.id ?? v;
                        };
                        if (v === "")
                            Spaces.linkNew(act, done);
                        else
                            Spaces.link(v, act, done);
                    }
                }
                SettingsButton {
                    visible: Spaces.canOpen && card.modelData.linked
                    text: "Close Apps…"
                    enabled: card.closing === ""
                    onClicked: {
                        card.closing = "asking";
                        Spaces.close(card.modelData.id, true);
                    }
                }
                SettingsButton {
                    visible: Spaces.canOpen && card.modelData.linked
                    text: "Open"
                    onClicked: Spaces.open(card.modelData.id)
                }
                SettingsButton {
                    text: card.isActive ? "Bring Back" : "Activate"
                    primary: !card.isActive
                    onClicked: Spaces.focus(card.modelData.id)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.glassBorder
            }

            // The space is an Activity, on every display; rename,
            // re-icon or remove it here.
            RowLayout {
                Layout.fillWidth: true
                visible: !card.editing
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    readonly property int windows: Spaces.windowCount(card.modelData.id)
                    text: `KDE Activity · every display${card.isActive ? " · showing" : ""}${windows > 0 ? ` · ${windows} window${windows === 1 ? "" : "s"}` : ""}`
                    color: Theme.subtext
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
                SettingsButton {
                    text: "Rename"
                    enabled: !Spaces.activityBusy
                    onClicked: card.managing = card.managing === "rename" ? "" : "rename"
                }
                SettingsButton {
                    text: "Icon"
                    primary: card.managing === "icon"
                    enabled: !Spaces.activityBusy
                    onClicked: card.managing = card.managing === "icon" ? "" : "icon"
                }
                SettingsButton {
                    text: "Remove…"
                    enabled: !Spaces.activityBusy && Spaces.spaces.length > 1
                    onClicked: card.managing = card.managing === "remove" ? "" : "remove"
                }
            }

            // The Activity's KDE icon.
            ActivityIconPicker {
                Layout.fillWidth: true
                visible: card.managing === "icon"
                current: card.modelData.kdeIcon
                onPicked: icon => {
                    card.managing = "";
                    Spaces.editActivity({ op: "icon", activity: card.modelData.activity, icon: icon });
                }
            }

            // Remove…, after saying what happens.
            RowLayout {
                Layout.fillWidth: true
                visible: card.managing === "remove"
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    readonly property string to: card.neighbour ? `“${card.neighbour.name}”` : "another Activity"
                    readonly property int n: card.ownWindows.length
                    text: [`Remove the KDE Activity “${card.modelData.name}”?`, n > 0 ? `Its ${n} window${n === 1 ? "" : "s"} move${n === 1 ? "s" : ""} to ${to}${card.isActive ? ", and Loft switches there" : ""}.` : (card.isActive ? `Loft switches to ${to}.` : ""), card.modelData.linked ? `Its Loft settings (“${card.modelData.id}”) stay in your library; Add Loft Settings → Use gives them to another Activity.` : "", card.rulesNaming.length > 0 ? `Window rules opening on it (${card.rulesNaming.join(", ")}) wait for an Activity with that name.` : "", card.modelData.key ? `${card.modelData.key.replace("Meta+", "⌘")} becomes free for the next new Activity.` : "", "Plasma loses it too; this can't be undone."].filter(s => s).join(" ")
                    color: Theme.warn
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                }
                SettingsButton {
                    text: "Cancel"
                    onClicked: card.managing = ""
                }
                SettingsButton {
                    text: "Remove"
                    primary: true
                    enabled: !Spaces.activityBusy
                    onClicked: {
                        card.managing = "";
                        Spaces.editActivity({ op: "remove", activity: card.modelData.activity });
                    }
                }
            }

            // Close Apps… confirmation.
            RowLayout {
                Layout.fillWidth: true
                visible: card.closing === "confirm"
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    readonly property var names: [...new Set(card.closeWindows.map(w => w.title || w.app))]
                    text: card.closeWindows.length === 0 ? `None of “${card.modelData.name}”'s apps has a window open in this Activity.` : `Close ${card.closeWindows.length} window${card.closeWindows.length === 1 ? "" : "s"} of “${card.modelData.name}”: ${names.join(", ")}? Apps with unsaved changes ask first. The KDE Activity and its other windows stay.`
                    color: Theme.warn
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                }
                SettingsButton {
                    text: "Cancel"
                    onClicked: card.closing = ""
                }
                SettingsButton {
                    visible: card.closeWindows.length > 0
                    text: "Close"
                    primary: true
                    onClicked: {
                        Spaces.close(card.modelData.id, false);
                        card.closing = "";
                    }
                }
            }

            // A linked Activity: one line per display role, role →
            // its apps → the display it is on now.
            Repeater {
                model: card.editing ? [] : card.appLines
                delegate: RowLayout {
                    id: appLine
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 10
                    Text {
                        Layout.preferredWidth: 70
                        text: appLine.modelData.role
                        color: Theme.subtext
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }
                    Text {
                        Layout.preferredWidth: 150
                        text: appLine.modelData.apps
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: page.displayOf(appLine.modelData.display)
                        color: Theme.subtext
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }
            }
            Repeater {
                model: card.editing ? [] : card.appNotes
                delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: modelData
                    color: Theme.subtext
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.italic: true
                    wrapMode: Text.Wrap
                }
            }

            Loader {
                Layout.fillWidth: true
                active: card.editing
                visible: active
                sourceComponent: SpaceEditor {
                    spaceId: card.modelData.id
                    onDeleted: page.selected = ""
                }
            }
        }
    }
}
