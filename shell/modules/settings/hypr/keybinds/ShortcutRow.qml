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
    property bool first: false              // the first of its card, without a line above it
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
        Rectangle { visible: !root.first; x: SLook.margin; width: parent.width - 2 * SLook.margin; height: 1; color: SLook.edge }

        Column {
            id: names
            anchors { left: parent.left; leftMargin: SLook.margin + (root.row.inset ? 20 : 0); right: keys.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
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
            anchors { right: parent.right; rightMargin: SLook.margin - 4; verticalCenter: parent.verticalCenter }
            width: Math.min(wide, parent.width * 0.68)
            readonly property real wide: {
                let w = 0;
                for (const c of children)
                    if (c.visible && c.width > 0)
                        w += c.width + spacing;
                return Math.max(0, w - spacing) + 1;
            }
            spacing: 6

            // what is on the row, from the right; most rows only have their keys, so the rest is made when it is needed
            Repeater {
                model: root.parts
                Loader {
                    required property string modelData
                    sourceComponent: root.kinds[modelData]
                }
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
            Item {
                visible: root.row.kind === "shortcut" && root.row.combos.length > 0 && root.slot === -2
                width: 30; height: 30
                Loader {
                    active: hover.hovered
                    sourceComponent: RowAction { icon: "add"; onClicked: root.page.record(root.row, -1) }
                }
            }
        }
    }

    readonly property var parts: {
        const r = root.row, out = [];
        if (root.slot !== -2) {
            if (r.kind === "other" && r.file !== "")
                out.push("file");
            out.push("cancel");
            if (root.slot >= 0 && r.kind !== "set" && !r.fresh)
                out.push("remove");
            out.push("wait");
            if (r.kind === "set" && !r.caps)
                out.push("mixed");
            return out;
        }
        if (r.kind === "set")
            out.push("open");
        if (r.kind === "other" && r.file !== "")
            out.push("file");
        if (r.kind === "own" && !r.fresh) {
            out.push("delete");
            if (!r.blocked)
                out.push("edit");
        }
        if (r.off === true && r.combos.length > 0)
            out.push("on");
        if (r.was)
            out.push("default");
        if (r.combos.length === 0 && !r.fresh)
            out.push("first");
        if (r.kind === "set")
            out.push(r.caps ? "caps" : "mixed");
        return out;
    }
    readonly property var kinds: ({
        open: openC, file: fileC, delete: deleteC, edit: editC, on: onC, default: defaultC, cancel: cancelC,
        remove: removeC, wait: waitC, first: firstC, mixed: mixedC, caps: capsC
    })
    Component { id: openC; RowAction { icon: "expand_more"; rotation: root.row.open ? 180 : 0; onClicked: root.page.toggleSet(root.row.name) } }
    Component { id: fileC; RowAction { icon: "open_in_new"; onClicked: root.page.openFile(root.row.file) } }
    Component { id: deleteC; RowAction { icon: "delete"; danger: true; onClicked: root.page.removeOwn(root.row.own) } }
    Component { id: editC; RowAction { icon: "edit"; onClicked: root.page.openEdit(root.row.own) } }
    Component { id: onC; SButton { text: "Turn on"; onClicked: root.page.turnOn(root.row) } }
    Component { id: defaultC; SButton { icon: "undo"; text: "Default"; onClicked: root.page.toDefault(root.row) } }
    Component { id: cancelC; SButton { text: "Cancel"; onClicked: root.page.stopRecording() } }
    Component { id: removeC; SButton { text: "Remove"; onClicked: root.page.removeKeys(root.row, root.slot) } }
    Component { id: firstC; SButton { text: "Add keys"; icon: "add"; onClicked: root.page.record(root.row, -1) } }
    Component { id: mixedC; Txt { height: 34; verticalAlignment: Text.AlignVCenter; text: "Different keys"; font.pixelSize: 12; color: Theme.subtext } }
    Component { id: capsC; KeyCaps { caps: root.row.caps ?? []; onClicked: root.page.record(root.row, 0) } }
    // waiting for the new keys
    Component {
        id: waitC
        Rectangle {
            width: hint.implicitWidth + 28
            height: 34
            radius: SLook.radius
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
                // it also cancels when it goes away; the page is waiting for another row then, or for none
                onCancelled: if (root.waiting) root.page.stopRecording()
                Component.onCompleted: Qt.callLater(catcher.start)
            }
            // keys that were refused: the same row waits again
            Connections {
                target: root
                function onWaitingChanged(): void { if (root.waiting) Qt.callLater(catcher.start); }
            }
        }
    }

    Loader {
        active: root.question !== null
        visible: active
        Layout.fillWidth: true
        Layout.leftMargin: 10
        Layout.rightMargin: 10
        Layout.bottomMargin: 8
        sourceComponent: Question { page: root.page; question: root.question }
    }
}
