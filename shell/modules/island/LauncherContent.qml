pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// Launcher: favourites as an icon row on top, most-used apps, then every app. Typing replaces all of
// that with plain results (apps first, then folders). Arrows move (Up from the top of the list goes into
// the favourites, Left/Right move there), Enter starts, right-click pins or hides.
Item {
    id: root
    // apps only: settings panels, system tools and terminal-only programs are never listed
    // tools (system settings, hardware tools like LACT…) are left out of the list, but show up when you
    // search for them, and always when added to launcherShown
    function isApp(a: var): bool {
        return !isTool(a) && root.listable(a);
    }
    function listable(a: var): bool {
        return !a.noDisplay && !Config.s.launcherHidden.includes(a.id);
    }
    function isTool(a: var): bool {
        if ((Config.s.launcherShown ?? []).includes(a.id))
            return false;
        const c = a.categories ?? [];
        if (a.runInTerminal || c.includes("ConsoleOnly"))
            return true;
        if (c.includes("Settings") || c.includes("HardwareSettings") || c.includes("PackageManager"))
            return true;
        if (c.includes("System") && !c.includes("TerminalEmulator") && !c.includes("Monitor") && !c.includes("FileManager"))
            return true;
        return false;
    }
    readonly property string query: search.text.trim().toLowerCase()
    readonly property var apps: DesktopEntries.applications.values.filter(a => root.isApp(a)).sort((a, b) => a.name.localeCompare(b.name))
    readonly property var searchable: DesktopEntries.applications.values.filter(a => root.listable(a))
    // favourites, in the saved order; an uninstalled or hidden app simply isn't shown
    readonly property var pinned: {
        const all = DesktopEntries.applications.values;
        return (Config.s.launcherPinned ?? []).map(id => all.find(a => a.id === id)).filter(a => a && root.listable(a));
    }
    // started at least twice and not already a favourite
    readonly property var mostUsed: root.apps.filter(a => Launcher.count(a.id) >= 2 && !Launcher.isPinned(a.id))
        .sort((a, b) => Launcher.count(b.id) - Launcher.count(a.id) || a.name.localeCompare(b.name)).slice(0, 4)

    // what the list shows: { kind: "head" | "app" | "folder", … }
    readonly property var rows: {
        const q = root.query;
        const out = [];
        if (!q) {
            if (root.mostUsed.length) {
                out.push({ kind: "head", text: "Most used" });
                for (const a of root.mostUsed) out.push({ kind: "app", app: a });
                out.push({ kind: "head", text: "All apps" });
            }
            for (const a of root.apps) out.push({ kind: "app", app: a });
            return out;
        }
        const scored = [];
        for (const a of root.searchable) {
            const name = a.name.toLowerCase();
            let s = 0;
            if (name.startsWith(q)) s = 100;
            else if (name.split(/[\s-]/).some(w => w.startsWith(q))) s = 80;
            else if (name.includes(q)) s = 60;
            else if ((a.genericName ?? "").toLowerCase().includes(q)) s = 40;
            else if ((a.keywords ?? []).some(k => k.toLowerCase().includes(q))) s = 30;
            else if ((a.comment ?? "").toLowerCase().includes(q)) s = 10;
            if (s > 0) {
                // apps a bit above tools; often-started apps win among equally good matches (at most +15,
                // so a name that starts with what you typed still beats a much-used app that only contains it)
                const used = Math.min(15, Math.log2(Launcher.count(a.id) + 1) * 4);
                scored.push({ a, s: s - (root.isTool(a) ? 5 : 0) + used });
            }
        }
        for (const x of scored.sort((x, y) => y.s - x.s)) out.push({ kind: "app", app: x.a });
        if (Launcher.foldersFor === q)
            for (const f of Launcher.folders) out.push({ kind: "folder", folder: f });
        return out;
    }
    function firstRow(): int {
        for (let i = 0; i < rows.length; i++)
            if (rows[i].kind !== "head") return i;
        return -1;
    }
    // the favourite the keyboard is on; -1: the keyboard is in the list
    property int pinSel: -1
    onPinnedChanged: pinSel = Math.min(pinSel, pinned.length - 1)
    // Up / Down: the next row that isn't a heading; above the list's first row are the favourites
    function step(d: int): void {
        const last = pinned.length - 1;
        if (pinSel >= 0) {
            const to = pinSel + d * pins.perRow;
            if (to >= 0 && to <= last)
                pinSel = to;
            else if (d > 0)     // a shorter line of favourites below, else back into the list
                pinSel = Math.floor(pinSel / pins.perRow) < Math.floor(last / pins.perRow) ? last : -1;
            return;
        }
        let i = list.currentIndex + d;
        while (i >= 0 && i < rows.length && rows[i].kind === "head") i += d;
        if (i >= 0 && i < rows.length)
            list.currentIndex = i;
        else if (d < 0 && pins.visible)
            pinSel = Math.floor(last / pins.perRow) * pins.perRow;
    }
    // Left / Right among the favourites
    function side(d: int): void {
        pinSel = Math.max(0, Math.min(pinned.length - 1, pinSel + d));
    }
    function launchSelected(): void {
        root.launch(pinSel >= 0 ? { kind: "app", app: pinned[pinSel] } : rows[list.currentIndex]);
    }
    onQueryChanged: {
        Launcher.searchFolders(query);
        root.menu = null;
        root.pinSel = -1;
    }
    onRowsChanged: {
        // keep the selection on a real row (folders arrive a moment after the apps)
        if (list.currentIndex < 0 || list.currentIndex >= rows.length || rows[list.currentIndex].kind === "head")
            list.currentIndex = firstRow();
    }
    Component.onCompleted: Launcher.refreshIndex(false)

    // right-click menu: { app, x, y, row } (row: opened on a list row, so "Hide" is offered)
    property var menu: null
    Connections {
        target: Panels
        function onOpenChanged() { root.menu = null; }
    }
    function openMenu(app: var, item: Item, mx: real, my: real, isRow: bool): void {
        const p = item.mapToItem(root, mx, my);
        root.menu = { app: app, x: p.x, y: p.y, row: isRow };
    }
    function launch(r: var): void {
        if (!r || r.kind === "head") return;
        if (r.kind === "folder") {
            Launcher.openFolder(r.folder.path);
        } else {
            Launcher.start(r.app);
        }
        Panels.close();
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 44
            radius: 22
            color: Theme.container
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 10
                Icon { text: "search"; color: Theme.subtext }
                TextInput {
                    SoftType {}
                    id: search
                    Layout.fillWidth: true
                    focus: true
                    color: Theme.text
                    selectionColor: Theme.primary
                    font.family: Config.s.font
                    font.pixelSize: 15
                    Component.onCompleted: forceActiveFocus()
                    onTextChanged: list.currentIndex = root.firstRow()
                    Keys.onDownPressed: root.step(1)
                    Keys.onUpPressed: root.step(-1)
                    // outside the favourites Left and Right stay the text cursor's
                    Keys.onLeftPressed: e => {
                        if (root.pinSel >= 0)
                            root.side(-1);
                        else
                            e.accepted = false;
                    }
                    Keys.onRightPressed: e => {
                        if (root.pinSel >= 0)
                            root.side(1);
                        else
                            e.accepted = false;
                    }
                    Keys.onReturnPressed: root.launchSelected()
                    Keys.onEnterPressed: root.launchSelected()
                    Keys.onEscapePressed: {
                        if (root.menu)
                            root.menu = null;
                        else
                            Panels.close();
                    }
                    Txt {
                        text: Config.s.launcherFolders ? "Search apps and folders" : "Search apps"
                        color: Theme.subtext
                        visible: !search.text
                        font.pixelSize: 15
                    }
                }
            }
        }

        // favourites: click to start, drag to reorder, right-click to unpin
        Flow {
            id: pins
            Layout.fillWidth: true
            visible: !root.query && root.pinned.length > 0
            spacing: 4
            readonly property int slotW: 70
            readonly property int slotH: 68
            readonly property int perRow: Math.max(1, Math.floor((width + spacing) / (slotW + spacing)))
            Repeater {
                model: root.pinned
                Item {
                    id: slot
                    required property var modelData
                    required property int index
                    width: pins.slotW
                    height: pins.slotH
                    z: pinArea.drag.active ? 10 : 0
                    Item {
                        id: body
                        width: slot.width
                        height: slot.height
                        Behavior on x { enabled: !pinArea.drag.active; NumberAnimation { duration: Config.animations ? 140 : 0; easing.type: Easing.OutCubic } }
                        Behavior on y { enabled: !pinArea.drag.active; NumberAnimation { duration: Config.animations ? 140 : 0; easing.type: Easing.OutCubic } }
                        Rectangle {
                            anchors.fill: parent
                            radius: 16
                            color: Theme.containerHigh
                            opacity: pinArea.containsMouse || pinArea.drag.active || slot.index === root.pinSel ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: Config.animations ? 100 : 0 } }
                        }
                        IconImage {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 8
                            implicitSize: 36
                            source: Theme.icon(slot.modelData.icon, "application-x-executable")
                        }
                        Txt {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 47
                            width: parent.width - 8
                            horizontalAlignment: Text.AlignHCenter
                            text: slot.modelData.name
                            font.pixelSize: 11
                            color: Theme.subtext
                        }
                    }
                    MouseArea {
                        id: pinArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        drag.target: body
                        drag.threshold: 8
                        // a drag must not also count as a click when the button is let go
                        property bool dragged: false
                        onPressed: dragged = false
                        onPositionChanged: if (drag.active) dragged = true
                        onReleased: {
                            if (!dragged)
                                return;
                            // the slot under the middle of the dragged tile becomes its new place
                            const cx = slot.x + body.x + slot.width / 2;
                            const cy = slot.y + body.y + slot.height / 2;
                            const col = Math.max(0, Math.min(pins.perRow - 1, Math.floor(cx / (pins.slotW + pins.spacing))));
                            const line = Math.max(0, Math.floor(cy / (pins.slotH + pins.spacing)));
                            body.x = 0;
                            body.y = 0;
                            Launcher.movePin(slot.index, line * pins.perRow + col);
                        }
                        onClicked: m => {
                            if (dragged)
                                return;
                            if (m.button === Qt.RightButton)
                                root.openMenu(slot.modelData, pinArea, m.x, m.y, false);
                            else if (root.menu)
                                root.menu = null;
                            else
                                root.launch({ kind: "app", app: slot.modelData });
                        }
                    }
                }
            }
        }
        Txt {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            visible: !root.query && root.pinned.length === 0
            text: "Right-click an app to pin it here"
            font.pixelSize: 11
            color: Theme.subtext
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.rows
            spacing: 2
            highlightMoveDuration: 120
            highlightResizeDuration: 0
            boundsBehavior: Flickable.StopAtBounds
            highlight: Rectangle { radius: 16; color: Theme.containerHigh; visible: root.pinSel < 0 }
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool head: modelData.kind === "head"
                readonly property bool folder: modelData.kind === "folder"
                width: ListView.view.width
                height: head ? 26 : 48
                Txt {
                    visible: row.head
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 4
                    text: row.head ? row.modelData.text : ""
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Theme.subtext
                }
                RowLayout {
                    visible: !row.head
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 12
                    IconImage {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        implicitSize: 34
                        source: row.head ? "" : row.folder ? Theme.icon("folder", "folder") : Theme.icon(row.modelData.app.icon, "application-x-executable")
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Txt {
                            Layout.fillWidth: true
                            text: row.head ? "" : row.folder ? row.modelData.folder.name : row.modelData.app.name
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Txt {
                            Layout.fillWidth: true
                            text: row.head ? "" : row.folder ? row.modelData.folder.shown : (row.modelData.app.genericName || row.modelData.app.comment || "")
                            visible: text !== ""
                            font.pixelSize: 11
                            color: Theme.subtext
                            // the end of a path says more than its start
                            elide: row.folder ? Text.ElideLeft : Text.ElideRight
                        }
                    }
                    Icon {
                        visible: !row.head && !row.folder && Launcher.isPinned(row.modelData.app.id)
                        text: "keep"
                        size: 14
                        color: Theme.subtext
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !row.head
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onEntered: {
                        list.currentIndex = row.index;
                        root.pinSel = -1;
                    }
                    // right-click opens the menu (pin, hide); nothing is pinned or hidden by the click itself
                    onClicked: m => {
                        if (m.button === Qt.RightButton) {
                            if (!row.folder)
                                root.openMenu(row.modelData.app, row, m.x, m.y, true);
                        } else if (root.menu) {
                            root.menu = null;
                        } else {
                            root.launch(row.modelData);
                        }
                    }
                }
            }
            Txt {
                anchors.centerIn: parent
                visible: root.query !== "" && root.rows.length === 0
                text: Launcher.indexing ? "No apps found. The folder list is still being built…" : "Nothing found"
                color: Theme.subtext
            }
        }
    }

    // while the menu is open nothing behind it reacts: a click outside only closes it
    MouseArea {
        anchors.fill: parent
        visible: root.menu !== null
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onClicked: root.menu = null
        onWheel: w => w.accepted = true
    }
    Rectangle {
        id: menuBox
        visible: root.menu !== null
        readonly property var app: root.menu ? root.menu.app : null
        readonly property bool isPinned: app ? Launcher.isPinned(app.id) : false
        width: 190
        height: menuCol.implicitHeight + 12
        x: root.menu ? Math.max(8, Math.min(root.width - width - 8, root.menu.x)) : 0
        y: root.menu ? Math.max(8, Math.min(root.height - height - 8, root.menu.y)) : 0
        radius: 14
        color: Theme.surface
        border.width: 1
        border.color: Theme.outline
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }   // clicks on the box's edge don't close it
        Column {
            id: menuCol
            x: 6
            y: 6
            width: parent.width - 12
            spacing: 2
            // the menu's lines; `act` says what a click does
            Repeater {
                model: {
                    const m = [{ label: menuBox.isPinned ? "Unpin" : "Pin to top", glyph: "keep", act: "pin" }];
                    if (Config.s.dockMode !== "off" && menuBox.app)
                        m.push({ label: DockApps.isPinned(menuBox.app.id) ? "Remove from dock" : "Keep in dock", glyph: "keep", act: "dock" });
                    if (root.menu !== null && root.menu.row)
                        m.push({ label: "Hide from launcher", glyph: "close", act: "hide" });   // undo in Settings → Launcher
                    return m;
                }
                Rectangle {
                    id: mi
                    required property var modelData
                    width: menuCol.width
                    height: 34
                    radius: 10
                    color: miArea.containsMouse ? Theme.containerHigh : "transparent"
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 10
                        spacing: 10
                        Icon { text: mi.modelData.glyph; size: 16; color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
                        Txt { text: mi.modelData.label; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
                    }
                    MouseArea {
                        id: miArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const id = menuBox.app.id;
                            if (mi.modelData.act === "hide")
                                Config.s.launcherHidden = [...Config.s.launcherHidden, id];
                            else if (mi.modelData.act === "dock")
                                DockApps.isPinned(id) ? DockApps.unpin(id) : DockApps.pin(id);
                            else if (menuBox.isPinned)
                                Launcher.unpin(id);
                            else
                                Launcher.pin(id);
                            root.menu = null;
                        }
                    }
                }
            }
        }
    }
}
