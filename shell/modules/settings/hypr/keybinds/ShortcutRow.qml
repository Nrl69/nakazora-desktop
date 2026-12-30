// One row of the Keybinds page (../KeybindsPage.qml): a shortcut's name, its keys, and under it the question when
// the keys pressed for it are taken. The page keeps what is being recorded and asked, so that a row can be made
// anew at any time.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "combo.js" as Combo

ColumnLayout {
    id: root
    required property var modelData         // see rows.js
    required property var page              // KeybindsPage
    readonly property var row: modelData
    // number of the combination that is being replaced, -1 for one more, -2 for none
    readonly property var waiting: page.recording?.id === row.id ? page.recording : null
    readonly property int slot: waiting?.slot ?? -2
    readonly property var question: page.question?.id === row.id ? page.question : null
    Layout.fillWidth: true
    spacing: 0

    Item {
        Layout.fillWidth: true
        implicitHeight: Math.max(50, Math.max(names.implicitHeight, keys.implicitHeight) + 14)
        HoverHandler { id: hover }

        Column {
            id: names
            anchors { left: parent.left; leftMargin: root.row.inset ? 34 : 14; right: keys.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 1
            Txt {
                width: parent.width
                text: root.row.name
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                opacity: root.row.combos.length ? 1 : 0.6
            }
            Txt {
                visible: text !== ""
                width: parent.width
                text: root.row.sub
                font.pixelSize: 11
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }

        Flow {
            id: keys
            // Filled from the right edge, so the children are in reverse order. A second line is only needed when
            // a shortcut has many keys.
            layoutDirection: Qt.RightToLeft
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            width: Math.min(wide, parent.width * 0.68)
            readonly property real wide: {
                let w = 0;
                for (const c of children)
                    if (c.visible && c.width > 0)
                        w += c.width + spacing;
                return Math.max(0, w - spacing) + 1;
            }
            spacing: 6

            RowAction {
                visible: root.row.kind === "set" && root.slot === -2
                icon: "expand_more"
                rotation: root.row.open ? 180 : 0
                onClicked: root.page.toggleSet(root.row.name)
            }
            RowAction {
                visible: root.row.kind === "other" && root.row.file !== ""
                icon: "open_in_new"
                onClicked: root.page.openFile(root.row.file)
            }
            RowAction {
                visible: root.row.kind === "own" && !root.row.fresh && root.slot === -2
                icon: "delete"
                danger: true
                onClicked: root.page.removeOwn(root.row.own)
            }
            RowAction {
                visible: root.row.kind === "own" && !root.row.blocked && !root.row.fresh && root.slot === -2
                icon: "edit"
                onClicked: root.page.openEdit(root.row.own)
            }
            SButton {
                visible: root.row.off === true && root.row.combos.length > 0 && root.slot === -2
                text: "Turn on"
                onClicked: root.page.turnOn(root.row)
            }
            SButton {
                visible: !!root.row.was && root.slot === -2
                icon: "undo"
                text: "Default"
                onClicked: root.page.toDefault(root.row)
            }
            SButton {
                visible: root.slot !== -2
                text: "Cancel"
                onClicked: root.page.stopRecording()
            }
            SButton {
                visible: root.slot >= 0 && root.row.kind !== "set" && !root.row.fresh
                text: "Remove"
                onClicked: root.page.removeKeys(root.row, root.slot)
            }
            // waiting for the new keys
            Rectangle {
                visible: root.slot !== -2
                width: hint.implicitWidth + 28
                height: 34
                radius: 11
                color: Qt.alpha(Theme.primary, 0.14)
                border.width: 2
                border.color: Theme.primary
                Txt {
                    id: hint
                    anchors.centerIn: parent
                    text: catcher.preview ? catcher.preview + " + …"
                        : root.row.kind === "set" ? "Hold the new keys and press any of the " + root.row.members.length
                        : root.row.fresh ? "Press the keys…" : "Press the new keys…"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
                KeyCatcher {
                    id: catcher
                    anchors.fill: parent
                    useUsTable: root.page.useUsTable
                    onRecorded: combo => root.page.recorded(root.row, root.slot, combo)
                    onCancelled: root.page.stopRecording()
                }
            }
            SButton {
                visible: root.row.combos.length === 0 && !root.row.fresh && root.slot === -2
                text: "Add keys"
                icon: "add"
                onClicked: root.page.record(root.row, -1)
            }
            Txt {
                visible: root.row.kind === "set" && !root.row.caps
                height: 34
                verticalAlignment: Text.AlignVCenter
                text: "Different keys"
                font.pixelSize: 12
                color: Theme.subtext
            }
            KeyCaps {
                visible: root.row.kind === "set" && !!root.row.caps && root.slot === -2
                caps: root.row.caps ?? []
                onClicked: root.page.record(root.row, 0)
            }
            Repeater {
                model: root.row.kind === "set" || root.slot >= 0 ? 0 : root.row.combos.length
                KeyCaps {
                    id: one
                    required property int index
                    readonly property int slot: root.row.combos.length - 1 - index
                    caps: Combo.caps(root.row.combos[slot] ?? "")
                    clickable: root.row.kind !== "other"
                    opacity: root.row.off ? 0.45 : 1
                    onClicked: root.page.record(root.row, one.slot)
                }
            }
            RowAction {
                visible: root.row.kind === "shortcut" && root.row.combos.length > 0 && root.slot === -2
                opacity: hover.hovered ? 1 : 0
                icon: "add"
                onClicked: root.page.record(root.row, -1)
            }
        }
    }

    onWaitingChanged: listen()
    Component.onCompleted: listen()
    function listen() {
        if (waiting)
            Qt.callLater(catcher.start);
        else
            catcher.stop();
    }

    Question {
        page: root.page
        question: root.question
    }
}
