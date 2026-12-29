pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Io
import Quickshell.Services.SystemTray
import qs
import qs.components
import qs.services

// System tray (the ^ next to the volume): the app icons in a row.
// Left click = the app's main action (open its window), right click = its menu (shown right here in
// the island, submenus open in place with a back row), middle click = secondary action, scroll = scroll.
Item {
    id: root

    readonly property var items: SystemTray.items.values
    property var menuItem: null          // tray item whose menu is open
    // the submenus opened inside that menu, by label (+ position as a fallback), top level first.
    // Not the entries themselves: some Electron apps rebuild
    // their whole menu with new entries whenever one label changes, which deletes the open submenu's entry
    // and would close the panel. Each level is looked up again in the level above.
    property var path: []
    readonly property var levels: [opener0, opener1, opener2, opener3, opener4]
    // how many of the opened submenus still exist in the app's current menu
    readonly property int depth: {
        let d = 0;
        while (d < path.length && d < levels.length - 1 && levels[d + 1].menu !== null)
            d++;
        return d;
    }
    readonly property var shown: levels[depth]
    property string hoverTitle: ""
    // apps without a main action (older libappindicator ones such as Steam): left click opens their
    // menu, like KDE does. Found by scripts/tray-menu-only.sh each time the tray opens.
    property var menuOnly: []
    Process {
        running: true
        command: [Quickshell.shellPath("scripts/tray-menu-only.sh")]
        stdout: StdioCollector { onStreamFinished: root.menuOnly = text.split("\n").filter(x => x) }
    }

    // tell the island how big to be: always the whole open menu (no scrolling; the island grows to fit,
    // only a menu taller than the screen scrolls — see Island.qml)
    readonly property int menuHeight: menuItem ? menuCol.implicitHeight + 4 : 0
    Binding { target: Panels; property: "trayMenuH"; value: root.menuHeight }
    Component.onDestruction: Panels.trayMenuH = 0

    function openMenu(item: var): void {
        Panels.hold();   // the panel resizes: if it shrinks away from under the pointer, that isn't "leaving"
        if (menuItem === item) {
            menuItem = null;
        } else {
            menuItem = item;
        }
        path = [];
    }
    function pick(entry: var, index: int): void {
        if (entry.hasChildren) {
            if (depth >= levels.length - 1)
                return;
            Panels.hold();
            path = [...path.slice(0, depth), { text: entry.text, index: index }];
            // ask the app for the submenu's current entries (some fill submenus only when they're shown)
            if (typeof entry.updateLayout === "function")
                entry.updateLayout();
            return;
        }
        entry.triggered();
        Panels.close();
    }
    // the submenu `want` ({text, index}) among a level's entries: same label first, else same position
    function find(op: var, want: var): var {
        const kids = op.children?.values ?? [];
        return kids.find(e => e.hasChildren && e.text === want.text) ?? (kids[want.index]?.hasChildren ? kids[want.index] : null);
    }

    // one opener per level; each one also keeps its level alive: an app menu nobody holds deletes its
    // entries, including the open submenu
    QsMenuOpener { id: opener0; menu: root.menuItem?.menu ?? null }
    QsMenuOpener { id: opener1; menu: root.path.length > 0 && opener0.menu ? root.find(opener0, root.path[0]) : null }
    QsMenuOpener { id: opener2; menu: root.path.length > 1 && opener1.menu ? root.find(opener1, root.path[1]) : null }
    QsMenuOpener { id: opener3; menu: root.path.length > 2 && opener2.menu ? root.find(opener2, root.path[2]) : null }
    QsMenuOpener { id: opener4; menu: root.path.length > 3 && opener3.menu ? root.find(opener3, root.path[3]) : null }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        anchors.topMargin: 10
        spacing: 6

        Row {
            Layout.alignment: Qt.AlignHCenter
            spacing: 4
            Repeater {
                model: root.items
                Rectangle {
                    id: cell
                    required property var modelData
                    width: 36
                    height: 36
                    radius: 12
                    color: root.menuItem === cell.modelData ? Theme.containerHigh : (ma.containsMouse ? Theme.container : "transparent")
                    Behavior on color { CAnim {} }
                    IconImage {
                        anchors.centerIn: parent
                        implicitSize: 22
                        source: Theme.icon(cell.modelData.icon, "")
                        asynchronous: true
                    }
                    // needs attention (e.g. unread messages)
                    Rectangle {
                        visible: cell.modelData.status === Status.NeedsAttention
                        width: 7; height: 7; radius: 4
                        anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 4
                        color: Theme.primary
                    }
                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        onContainsMouseChanged: {
                            if (containsMouse)
                                root.hoverTitle = cell.modelData.tooltipTitle || cell.modelData.title || cell.modelData.id;
                            else if (root.hoverTitle === (cell.modelData.tooltipTitle || cell.modelData.title || cell.modelData.id))
                                root.hoverTitle = "";
                        }
                        onClicked: m => {
                            const it = cell.modelData;
                            if (m.button === Qt.RightButton || (m.button === Qt.LeftButton && (it.onlyMenu || root.menuOnly.includes(it.id)))) {
                                if (it.hasMenu)
                                    root.openMenu(it);
                            } else if (m.button === Qt.MiddleButton) {
                                it.secondaryActivate();
                            } else {
                                it.activate();
                                Panels.close();
                            }
                        }
                        onWheel: w => cell.modelData.scroll(w.angleDelta.y !== 0 ? w.angleDelta.y : w.angleDelta.x, w.angleDelta.y === 0)
                    }
                }
            }
        }

        // name of the hovered app (or the one whose menu is open)
        Txt {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            // the hovered app's name; otherwise a hint (keeps the panel the same size while you hover)
            text: root.hoverTitle || (root.menuItem ? (root.menuItem.tooltipTitle || root.menuItem.title || root.menuItem.id) : "Click to open  ·  right-click for options")
            font.pixelSize: 11
            color: Theme.subtext
            elide: Text.ElideRight
        }

        Flickable {
            id: menuFlick
            visible: root.menuItem !== null
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentHeight: menuCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            // only a menu taller than the screen scrolls; otherwise a click that moved a few pixels was
            // taken as the start of a drag and never reached the row
            interactive: contentHeight > height + 1
            ColumnLayout {
                id: menuCol
                width: parent.width
                spacing: 0

                // back to the parent menu
                MenuRow {
                    visible: root.depth > 0
                    icon: "arrow_back"
                    text: "Back"
                    onActivated: { Panels.hold(); root.path = root.path.slice(0, root.depth - 1); }
                }
                Repeater {
                    model: root.shown.children
                    Item {
                        id: er
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        implicitHeight: modelData.isSeparator ? 9 : 34
                        Rectangle {
                            visible: er.modelData.isSeparator
                            anchors.centerIn: parent
                            width: parent.width - 16
                            height: 1
                            color: Theme.outline
                            opacity: 0.5
                        }
                        MenuRow {
                            visible: !er.modelData.isSeparator
                            anchors.fill: parent
                            entry: er.modelData
                            text: er.modelData.text.replace(/_(?!_)/g, "")   // drop mnemonic underscores
                            iconSource: er.modelData.icon
                            enabled: er.modelData.enabled
                            onActivated: root.pick(er.modelData, er.index)
                        }
                    }
                }
            }
        }
    }

    // one row of a menu: icon or check mark, text, arrow for submenus
    component MenuRow: Rectangle {
        id: mr
        property var entry: null
        property string text
        property string icon: ""
        property string iconSource: ""
        signal activated()
        Layout.fillWidth: true
        implicitHeight: 34
        radius: 10
        opacity: enabled ? 1 : 0.4
        color: rma.containsMouse && enabled ? Theme.container : "transparent"
        Behavior on color { CAnim {} }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 10
            Item {
                Layout.preferredWidth: 18
                Layout.preferredHeight: 18
                Icon {
                    anchors.centerIn: parent
                    size: 16
                    visible: text !== ""
                    text: mr.icon !== "" ? mr.icon
                        : (mr.entry && mr.entry.buttonType !== QsMenuButtonType.None
                            ? (mr.entry.checkState === Qt.Checked ? (mr.entry.buttonType === QsMenuButtonType.RadioButton ? "radio_button_checked" : "check_box")
                                                                  : (mr.entry.buttonType === QsMenuButtonType.RadioButton ? "radio_button_unchecked" : "check_box_outline_blank"))
                            : "")
                    color: Theme.subtext
                }
                IconImage {
                    anchors.centerIn: parent
                    implicitSize: 16
                    visible: mr.icon === "" && mr.iconSource !== "" && !(mr.entry && mr.entry.buttonType !== QsMenuButtonType.None)
                    source: Theme.icon(mr.iconSource, "")
                    asynchronous: true
                }
            }
            Txt {
                Layout.fillWidth: true
                text: mr.text
                font.pixelSize: 13
                elide: Text.ElideRight
            }
            Icon {
                visible: !!mr.entry?.hasChildren
                text: "chevron_right"
                size: 16
                color: Theme.subtext
            }
        }
        MouseArea {
            id: rma
            anchors.fill: parent
            hoverEnabled: true
            enabled: mr.enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: mr.activated()
        }
    }
}
