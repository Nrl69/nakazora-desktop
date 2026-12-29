pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.components
import qs.components.settings
import qs.services

// Startup & environment.
// Adapted from HyprMod (GPL-3.0).
// - Autostart:   HyprConf.d.autostart [{ cmd, enabled }] -> hl.exec_cmd(cmd) inside hl.on("hyprland.start")
// - Environment: HyprConf.d.env [{ name, value }]        -> hl.env(name, value) at the top of the generated file
// Every change is saved at once (HyprConf.update). Both only take effect the next time Hyprland starts:
// a config reload does not re-run hyprland.start.
ColumnLayout {
    id: page
    spacing: 12

    // Cursor variables belong to the Cursor page.
    readonly property var reserved: ["XCURSOR_THEME", "XCURSOR_SIZE", "HYPRCURSOR_THEME", "HYPRCURSOR_SIZE"]
    readonly property var autostart: HyprConf.d.autostart ?? []
    readonly property var envList: HyprConf.d.env ?? []
    // env rows keep their index into HyprConf.d.env, so the reserved entries are never rewritten
    readonly property var envRows: envList.map((e, i) => ({ e: e, i: i })).filter(x => !reserved.includes(x.e.name))
    readonly property var cursorVars: reserved.filter(r => envList.some(e => e.name === r))

    // Installed apps. Quickshell's list already leaves out Hidden/NoDisplay entries;
    // entries without an Exec line are dropped here. `cmd` is ready for sh -c.
    readonly property var appIndex: {
        const list = DesktopEntries.applications.values.filter(a => a.command && a.command.length > 0);
        list.sort((a, b) => a.name.localeCompare(b.name));
        return list.map(a => {
            const cmd = page.shellJoin(a.command);
            return { e: a, cmd: cmd, base: page.basename(a.command[0]), hay: (a.name + "\n" + a.comment + "\n" + cmd).toLowerCase() };
        });
    }

    // last removed entry, for the Undo row
    property var removed: null

    // ── helpers ─────────────────────────────────────────
    // DesktopEntry.command is already split, unquoted and stripped of %-field codes (%% -> %).
    // hl.exec_cmd runs `sh -c`, so quote each argument again.
    function shq(a: string): string {
        return /^[A-Za-z0-9_@%+=:,.\/-]+$/.test(a) ? a : "'" + a.replace(/'/g, "'\\''") + "'";
    }
    function shellJoin(l: var): string {
        return Array.from(l ?? []).map(a => page.shq(String(a))).join(" ");
    }
    function basename(p: var): string {
        return String(p ?? "").split("/").pop();
    }
    // exact command first, then the first word's basename
    function matchApp(cmd: string): var {
        const c = cmd.trim();
        if (!c)
            return null;
        const idx = appIndex;
        for (const x of idx)
            if (x.cmd === c)
                return x.e;
        const first = c.split(/\s+/)[0];
        if (/["'\\]/.test(first))      // quotes or backslashes in the first word cannot be split safely: no match
            return null;
        const b = basename(first);
        if (!b)
            return null;
        for (const x of idx)
            if (x.base === b)
                return x.e;
        return null;
    }

    function submit(dlg: var): void {
        if (dlg.canAccept) {
            dlg.accepted();
            dlg.close();
        }
    }
    function cancel(dlg: var): void {
        dlg.rejected();
        dlg.close();
    }

    function removeAt(kind: string, i: int, label: string): void {
        const item = HyprConf.d[kind][i];
        if (item === undefined)
            return;
        const saved = JSON.parse(JSON.stringify(item));
        HyprConf.update(n => n[kind].splice(i, 1));
        removed = { kind: kind, item: saved, index: i, label: label };
        undoTimer.restart();
    }
    function undoRemove(): void {
        const r = removed;
        if (!r)
            return;
        removed = null;
        undoTimer.stop();
        HyprConf.update(n => n[r.kind].splice(Math.min(r.index, n[r.kind].length), 0, r.item));
    }
    Timer {
        id: undoTimer
        interval: 10000
        onTriggered: page.removed = null
    }

    // ── autostart actions ───────────────────────────────
    function openAuto(i: int): void {
        autoDlg.idx = i;
        autoDlg.orig = i >= 0 ? String(page.autostart[i]?.cmd ?? "") : "";
        cmdField.text = autoDlg.orig;
        appFilter.text = "";
        autoDlg.open();
        Qt.callLater(() => cmdField.focusField());
    }
    function saveAuto(i: int, orig: string, cmd: string): void {
        HyprConf.update(n => {
            let k = -1;
            if (i >= 0)
                k = String(n.autostart[i]?.cmd ?? "") === orig ? i : n.autostart.findIndex(a => String(a.cmd ?? "") === orig);
            if (k >= 0)
                n.autostart[k] = Object.assign({}, n.autostart[k], { cmd: cmd });   // keeps `enabled`
            else
                n.autostart.push({ cmd: cmd, enabled: true });
        });
    }
    function toggleAuto(i: int): void {
        HyprConf.update(n => {
            const a = n.autostart[i];
            if (a)
                a.enabled = a.enabled === false;
        });
    }
    // order = order of the hl.exec_cmd calls (they are async, so one does not wait for the previous)
    function moveAuto(i: int, delta: int): void {
        const j = i + delta;
        HyprConf.update(n => {
            if (i < 0 || i >= n.autostart.length || j < 0 || j >= n.autostart.length)
                return;
            const [x] = n.autostart.splice(i, 1);
            n.autostart.splice(j, 0, x);
        });
    }

    // ── env actions ─────────────────────────────────────
    function openEnv(i: int): void {
        const e = i >= 0 ? page.envList[i] : null;
        envDlg.idx = i;
        envDlg.orig = e ? String(e.name ?? "") : "";
        envName.text = e ? String(e.name ?? "") : "";
        envValue.text = e ? String(e.value ?? "") : "";
        envDlg.open();
        Qt.callLater(() => (i >= 0 ? envValue : envName).focusField());
    }
    function saveEnv(i: int, orig: string, name: string, value: string): void {
        HyprConf.update(n => {
            let k = -1;
            if (i >= 0)
                k = n.env[i]?.name === orig ? i : n.env.findIndex(e => e.name === orig);
            if (k < 0)   // adding a name that is already set replaces its value instead of adding a duplicate
                k = n.env.findIndex(e => e.name === name && !page.reserved.includes(e.name));
            if (k >= 0)
                n.env[k] = { name: name, value: value };
            else
                n.env.push({ name: name, value: value });
        });
    }

    // ── Autostart ───────────────────────────────────────
    SGroup {
        title: "Autostart"

        SRow {
            label: "Programs started with Hyprland"
            sub: "Started once when Hyprland starts, top to bottom (each one does not wait for the previous). Changes apply from your next login; the play button runs a command now so you can try it."
            SButton { text: "Add"; icon: "add"; enabled: HyprConf.loaded; onClicked: page.openAuto(-1) }
        }
        Repeater {
            model: page.autostart
            AutostartRow {}
        }
        Hint {
            visible: HyprConf.loaded && page.autostart.length === 0
            text: "Nothing starts with Hyprland yet. Add a program, or pick one of your installed apps."
        }
        UndoRow { kind: "autostart" }
    }

    // ── Environment variables ───────────────────────────
    SGroup {
        title: "Environment variables"

        SRow {
            label: "Variables for every app"
            sub: "Set with hl.env when Hyprland starts. Apps started after your next login get the new values; programs already running keep their old environment."
            SButton { text: "Add"; icon: "add"; enabled: HyprConf.loaded; onClicked: page.openEnv(-1) }
        }
        Repeater {
            model: page.envRows
            EnvRow {}
        }
        Hint {
            visible: HyprConf.loaded && page.envRows.length === 0
            text: "No variables set. Add one to export it to every app Hyprland starts."
        }
        // cursor variables are kept but edited on the Cursor page (read-only note)
        Item {
            visible: page.cursorVars.length > 0
            Layout.fillWidth: true
            implicitHeight: Math.max(48, noteTxt.implicitHeight + 20)
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 12
                Item {
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    Icon { anchors.centerIn: parent; text: "arrow_selector_tool"; size: 20; color: Theme.subtext }
                }
                Txt {
                    id: noteTxt
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                    font.pixelSize: 12
                    color: Theme.subtext
                    text: "Cursor theme and size variables (" + page.cursorVars.join(", ") + ") are set on the Cursor page."
                }
            }
        }
        UndoRow { kind: "env" }
    }

    // ── Add / edit a program ────────────────────────────
    SDialog {
        id: autoDlg
        property int idx: -1          // -1 = add
        property string orig: ""      // command when the dialog opened (edit)
        readonly property string cmd: cmdField.text.trim()
        readonly property string query: appFilter.text.trim().toLowerCase()
        title: idx < 0 ? "Add program" : "Edit program"
        acceptText: idx < 0 ? "Add" : "Save"
        canAccept: cmd !== ""
        onAccepted: page.saveAuto(idx, orig, cmd)

        SRow {
            label: "Pick an app"
            sub: "Fills in the command; you can still edit it."
            Row {
                spacing: 8
                LineField {
                    id: appFilter
                    width: 140
                    glyph: "search"
                    placeholder: "Filter"
                    onCancelled: page.cancel(autoDlg)
                }
                Dropdown {
                    id: appPick
                    width: 230
                    readonly property var shown: page.appIndex.filter(x => !autoDlg.query || x.hay.includes(autoDlg.query))
                    options: shown.map(x => ({ value: x.e.id, label: x.e.name, icon: x.e.icon }))
                    current: page.appIndex.find(x => x.cmd === autoDlg.cmd)?.e.id
                    placeholder: shown.length === 0 ? "No apps match"
                               : autoDlg.query ? shown.length + (shown.length === 1 ? " app matches" : " apps match")
                               : "Pick an app"
                    onPicked: v => {
                        const e = DesktopEntries.byId(v);
                        if (e)
                            cmdField.text = page.shellJoin(e.command);
                        cmdField.focusField();
                    }
                }
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            spacing: 6
            Caption { text: "Command" }
            LineField {
                id: cmdField
                Layout.fillWidth: true
                mono: true
                placeholder: "e.g. waybar  or  swaybg -i ~/wall.png"
                onSubmitted: page.submit(autoDlg)
                onCancelled: page.cancel(autoDlg)
            }
            Txt {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.pixelSize: 11
                color: Theme.subtext
                text: "Run with sh -c, so quotes, pipes and && work."
            }
            Txt {
                visible: autoDlg.idx < 0 && autoDlg.cmd !== "" && page.autostart.some(a => a.cmd === autoDlg.cmd)
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.pixelSize: 11
                color: Theme.subtext
                text: "This command is already in the list."
            }
            Txt {
                visible: autoDlg.cmd !== ""
                Layout.fillWidth: true
                Layout.topMargin: 4
                textFormat: Text.PlainText
                wrapMode: Text.WrapAnywhere
                elide: Text.ElideNone
                font.family: Config.s.monoFont
                font.pixelSize: 11
                color: Theme.subtext
                text: "hl.exec_cmd(" + HyprConf.lua(autoDlg.cmd) + ")"
            }
        }
    }

    // ── Add / edit a variable ───────────────────────────
    SDialog {
        id: envDlg
        property int idx: -1          // index in HyprConf.d.env, -1 = add
        property string orig: ""      // name when the dialog opened (edit)
        readonly property string nm: envName.text.trim()
        readonly property string vl: envValue.text.trim()
        readonly property bool nameOk: /^[A-Za-z_][A-Za-z0-9_]*$/.test(nm)
        readonly property bool reservedBlocked: page.reserved.includes(nm) && nm !== orig
        readonly property int dupAt: page.envList.findIndex((e, i) => e.name === nm && i !== idx)
        readonly property bool renameClash: idx >= 0 && dupAt >= 0
        readonly property string error: nm !== "" && !nameOk ? "Name must start with a letter or underscore and contain only letters, digits and underscores."
                                      : reservedBlocked ? nm + " is set on the Cursor page."
                                      : renameClash ? nm + " is already in the list; edit that entry instead."
                                      : ""
        title: idx < 0 ? "Add variable" : "Edit variable"
        acceptText: idx < 0 ? "Add" : "Save"
        canAccept: nameOk && !reservedBlocked && !renameClash && vl !== ""
        onAccepted: page.saveEnv(idx, orig, nm, vl)

        Txt {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            font.pixelSize: 12
            color: Theme.subtext
            text: "Hyprland exports the variable to every program it starts. It takes effect from your next login."
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            spacing: 6
            Caption { text: "Name" }
            LineField {
                id: envName
                Layout.fillWidth: true
                mono: true
                placeholder: "QT_QPA_PLATFORM"
                onSubmitted: envValue.focusField()
                onCancelled: page.cancel(envDlg)
            }
            Txt {
                visible: envDlg.error !== ""
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                textFormat: Text.PlainText
                font.pixelSize: 11
                color: Theme.error
                text: envDlg.error
            }
            Caption { text: "Value"; Layout.topMargin: 4 }
            LineField {
                id: envValue
                Layout.fillWidth: true
                mono: true
                placeholder: "wayland;xcb"
                onSubmitted: page.submit(envDlg)
                onCancelled: page.cancel(envDlg)
            }
            Txt {
                visible: envDlg.vl.includes("$")
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.pixelSize: 11
                color: Theme.subtext
                text: "Written as-is: $VARIABLES are not expanded."
            }
            Txt {
                visible: envDlg.idx < 0 && envDlg.nameOk && !envDlg.reservedBlocked && envDlg.dupAt >= 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                textFormat: Text.PlainText
                font.pixelSize: 11
                color: Theme.subtext
                text: envDlg.nm + " is already set; this replaces its value."
            }
            Txt {
                Layout.fillWidth: true
                Layout.topMargin: 4
                textFormat: Text.PlainText
                wrapMode: Text.WrapAnywhere
                elide: Text.ElideNone
                font.family: Config.s.monoFont
                font.pixelSize: 11
                color: Theme.subtext
                text: envDlg.nm !== "" && envDlg.vl !== "" ? "hl.env(" + HyprConf.lua(envDlg.nm) + ", " + HyprConf.lua(envDlg.vl) + ")" : "(entry incomplete)"
            }
        }
    }

    // ── components ──────────────────────────────────────
    // one autostart entry: app icon + name (or the command), enable switch, run now, edit, delete, reorder
    component AutostartRow: Item {
        id: ar
        required property var modelData
        required property int index
        readonly property string cmd: String(modelData?.cmd ?? "")
        readonly property bool isOn: modelData?.enabled !== false
        readonly property var app: page.matchApp(cmd)
        property bool ran: false
        Layout.fillWidth: true
        implicitHeight: 56

        Rectangle {
            anchors.fill: parent
            radius: 18
            color: arHit.containsMouse ? Qt.alpha(Theme.containerHigh, 0.5) : "transparent"
            Behavior on color { CAnim {} }
        }
        MouseArea {
            id: arHit
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: page.openAuto(ar.index)
        }
        Timer {
            id: ranTimer
            interval: 1200
            onTriggered: ar.ran = false
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 10
            spacing: 12
            Item {
                Layout.preferredWidth: 32
                Layout.preferredHeight: 32
                opacity: ar.isOn ? 1 : 0.5
                Behavior on opacity { Anim { spring: false } }
                IconImage {
                    visible: ar.app !== null
                    anchors.centerIn: parent
                    implicitSize: 30
                    source: ar.app ? Theme.icon(ar.app.icon, "application-x-executable") : ""
                }
                Icon {
                    visible: ar.app === null
                    anchors.centerIn: parent
                    text: "terminal"
                    size: 22
                    color: Theme.subtext
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                opacity: ar.isOn ? 1 : 0.5
                Behavior on opacity { Anim { spring: false } }
                Txt {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    font.family: ar.app ? Config.s.font : Config.s.monoFont
                    text: ar.app ? ar.app.name : ar.cmd
                }
                Txt {
                    visible: ar.app !== null
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    font.family: Config.s.monoFont
                    font.pixelSize: 11
                    color: Theme.subtext
                    text: ar.cmd
                }
            }
            RowLayout {
                spacing: 4
                IconButton {
                    visible: page.autostart.length > 1
                    size: 30; iconSize: 18
                    icon: "arrow_upward"
                    enabled: ar.index > 0
                    opacity: enabled ? 1 : 0.3
                    onClicked: page.moveAuto(ar.index, -1)
                }
                IconButton {
                    visible: page.autostart.length > 1
                    size: 30; iconSize: 18
                    icon: "arrow_downward"
                    enabled: ar.index < page.autostart.length - 1
                    opacity: enabled ? 1 : 0.3
                    onClicked: page.moveAuto(ar.index, 1)
                }
                SSwitch {
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    on: ar.isOn
                    onToggled: page.toggleAuto(ar.index)
                }
                IconButton {
                    size: 30; iconSize: 18
                    icon: ar.ran ? "check" : "play_arrow"
                    active: ar.ran
                    enabled: ar.cmd.trim() !== ""
                    opacity: enabled ? 1 : 0.3
                    onClicked: {
                        Quickshell.execDetached(["sh", "-c", ar.cmd]);
                        ar.ran = true;
                        ranTimer.restart();
                    }
                }
                IconButton {
                    size: 30; iconSize: 18
                    icon: "edit"
                    onClicked: page.openAuto(ar.index)
                }
                IconButton {
                    size: 30; iconSize: 18
                    icon: "delete"
                    onClicked: page.removeAt("autostart", ar.index, ar.app ? ar.app.name : ar.cmd)
                }
            }
        }
    }

    // one environment variable: name over value, edit, delete. modelData = { e: {name, value}, i: index in d.env }
    component EnvRow: Item {
        id: er
        required property var modelData
        readonly property int envIndex: modelData.i
        readonly property string varName: String(modelData.e?.name ?? "")
        readonly property string varValue: String(modelData.e?.value ?? "")
        Layout.fillWidth: true
        implicitHeight: 56

        Rectangle {
            anchors.fill: parent
            radius: 18
            color: erHit.containsMouse ? Qt.alpha(Theme.containerHigh, 0.5) : "transparent"
            Behavior on color { CAnim {} }
        }
        MouseArea {
            id: erHit
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: page.openEnv(er.envIndex)
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 10
            spacing: 12
            Item {
                Layout.preferredWidth: 32
                Layout.preferredHeight: 32
                Icon { anchors.centerIn: parent; text: "variables"; size: 22; color: Theme.subtext }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Txt {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    font.family: Config.s.monoFont
                    text: er.varName
                }
                Txt {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    font.family: Config.s.monoFont
                    font.pixelSize: 11
                    color: Theme.subtext
                    text: er.varValue !== "" ? er.varValue : "(empty)"
                }
            }
            RowLayout {
                spacing: 4
                IconButton {
                    size: 30; iconSize: 18
                    icon: "edit"
                    onClicked: page.openEnv(er.envIndex)
                }
                IconButton {
                    size: 30; iconSize: 18
                    icon: "delete"
                    onClicked: page.removeAt("env", er.envIndex, er.varName)
                }
            }
        }
    }

    // "Removed X. [Undo]" at the bottom of a card, for 10 s after a delete
    component UndoRow: Item {
        id: ur
        property string kind
        readonly property bool shown: page.removed !== null && page.removed.kind === kind
        visible: shown
        Layout.fillWidth: true
        implicitHeight: 48
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 10
            spacing: 12
            Item {
                Layout.preferredWidth: 32
                Layout.preferredHeight: 32
                Icon { anchors.centerIn: parent; text: "delete"; size: 20; color: Theme.subtext }
            }
            Txt {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                font.pixelSize: 12
                color: Theme.subtext
                text: ur.shown ? "Removed “" + page.removed.label + "”." : ""
            }
            SButton { text: "Undo"; icon: "undo"; onClicked: page.undoRemove() }
        }
    }

    // short muted text inside a card (empty states)
    component Hint: Txt {
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 14
        Layout.topMargin: 2
        Layout.bottomMargin: 12
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
        font.pixelSize: 12
        color: Theme.subtext
    }

    // small heading above a dialog field
    component Caption: Txt {
        font.pixelSize: 12
        font.weight: Font.DemiBold
        color: Theme.subtext
    }

    // Text field for the dialogs. Unlike SField, `text` is live (two-way), so Save reads what is typed
    // even without Enter. Enter -> submitted(), Esc -> cancelled().
    component LineField: Rectangle {
        id: lf
        property alias text: input.text
        property string placeholder
        property bool mono: false
        property string glyph: ""
        signal submitted()
        signal cancelled()
        function focusField(): void {
            input.forceActiveFocus();
            input.cursorPosition = input.text.length;
        }
        implicitWidth: 260
        implicitHeight: 34
        radius: 12
        color: Theme.containerHigh
        border.width: input.activeFocus ? 1 : 0
        border.color: Theme.primary
        Icon {
            visible: lf.glyph !== ""
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            text: lf.glyph
            size: 16
            color: Theme.subtext
        }
        TextInput {
            SoftType {}
            id: input
            anchors.fill: parent
            anchors.leftMargin: lf.glyph !== "" ? 32 : 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.family: lf.mono ? Config.s.monoFont : Config.s.font
            font.pixelSize: 13
            clip: true
            selectByMouse: true
            onAccepted: lf.submitted()
            Keys.onEscapePressed: lf.cancelled()
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                visible: !input.text && !input.activeFocus
                text: lf.placeholder
                font.family: lf.mono ? Config.s.monoFont : Config.s.font
                color: Theme.subtext
            }
        }
    }
}
