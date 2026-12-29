pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components

// To-do lists in tabs, each with a checklist and free notes under it. Saved to todos.json in the state dir:
// { tabs: [{ id, name, items: [{ id, text, done }], notes }], current }
// Enter adds a task; click the circle to tick it; double-click a task or a tab to rename it.
Item {
    id: root

    property var tabs: []
    property int current: 0
    property bool loaded: false
    readonly property var tab: tabs[Math.min(current, tabs.length - 1)] ?? null
    readonly property int doneCount: tab ? tab.items.filter(i => i.done).length : 0

    function newId(): real {
        return Date.now() + Math.floor(Math.random() * 1000);
    }
    // every change replaces the array (so the bindings see it) and is saved a moment later
    function setTabs(t: var): void {
        tabs = t;
        saveTimer.restart();
    }
    function editTab(fn: var): void {
        const t = tabs.slice();
        const i = Math.min(current, t.length - 1);
        t[i] = Object.assign({}, t[i]);
        fn(t[i]);
        setTabs(t);
    }
    function addTab(): void {
        const t = tabs.slice();
        t.push({ id: newId(), name: "List " + (t.length + 1), items: [], notes: "" });
        setTabs(t);
        current = t.length - 1;
    }
    function closeTab(i: int): void {
        if (tabs.length <= 1)
            return;
        const t = tabs.slice();
        t.splice(i, 1);
        if (current >= i && current > 0)
            current--;
        setTabs(t);
    }
    function renameTab(i: int, name: string): void {
        const n = name.trim();
        if (!n)
            return;
        const t = tabs.slice();
        t[i] = Object.assign({}, t[i], { name: n });
        setTabs(t);
    }
    function addItem(text: string): void {
        const s = text.trim();
        if (!s)
            return;
        editTab(tb => tb.items = tb.items.concat([{ id: newId(), text: s, done: false }]));
    }
    function setItem(id: real, change: var): void {
        editTab(tb => tb.items = tb.items.map(it => it.id === id ? Object.assign({}, it, change) : it));
    }
    function removeItem(id: real): void {
        editTab(tb => tb.items = tb.items.filter(it => it.id !== id));
    }
    function clearDone(): void {
        editTab(tb => tb.items = tb.items.filter(it => !it.done));
    }

    FileView {
        id: store
        path: Quickshell.statePath("todos.json")
        atomicWrites: true
        onLoaded: {
            try {
                const d = JSON.parse(text());
                root.tabs = Array.isArray(d.tabs) && d.tabs.length ? d.tabs : [];
                root.current = Math.max(0, Math.min(d.current ?? 0, root.tabs.length - 1));
            } catch (e) {
                console.warn("todo: unreadable todos.json, not overwriting it until you change something", e);
            }
            if (!root.tabs.length)
                root.tabs = [{ id: root.newId(), name: "To-do", items: [], notes: "" }];
            root.loaded = true;
        }
        onLoadFailed: err => {
            if (err !== FileViewError.FileNotFound)
                console.warn("todo: could not read todos.json", err);
            root.tabs = [{ id: root.newId(), name: "To-do", items: [], notes: "" }];
            root.loaded = true;
        }
    }
    Timer {
        id: saveTimer
        interval: 400
        onTriggered: if (root.loaded) store.setText(JSON.stringify({ tabs: root.tabs, current: root.current }))
    }
    onCurrentChanged: if (loaded) saveTimer.restart()
    // unloading (a game started) mid-edit: write what's pending now
    Component.onDestruction: if (saveTimer.running) store.setText(JSON.stringify({ tabs: root.tabs, current: root.current }))

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Flickable {
                id: tabStrip
                Layout.fillWidth: true
                implicitHeight: 28
                contentWidth: tabRow.width
                clip: true
                interactive: contentWidth > width
                flickableDirection: Flickable.HorizontalFlick
                boundsBehavior: Flickable.StopAtBounds
                Row {
                    id: tabRow
                    spacing: 6
                    Repeater {
                        model: root.tabs
                        TabPill {}
                    }
                }
            }
            IconButton { icon: "add"; size: 28; iconSize: 15; onClicked: root.addTab() }
        }

        Field {
            id: addField
            Layout.fillWidth: true
            hint: "Add a task…"
            onAccepted: {
                root.addItem(text);
                text = "";
            }
            onCancel: {
                text = "";
                input.focus = false;
            }
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 80
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            model: root.tab ? root.tab.items : []
            delegate: TaskRow {}
            Txt {
                anchors.centerIn: parent
                visible: list.count === 0
                text: "Nothing to do"
                font.pixelSize: 12
                color: Theme.subtext
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Txt {
                Layout.fillWidth: true
                text: "Notes"
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.6
                color: Theme.subtext
            }
            Txt {
                visible: root.doneCount > 0
                text: "Clear " + root.doneCount + " done"
                font.pixelSize: 11
                color: clearMa.containsMouse ? Theme.text : Theme.subtext
                MouseArea { id: clearMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.clearDone() }
            }
        }

        // free notes for this tab
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 120
            radius: 12
            color: Theme.container
            Flickable {
                id: notesFlick
                anchors.fill: parent
                anchors.margins: 8
                contentHeight: notes.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                TextEdit {
                    SoftType {}
                    id: notes
                    width: notesFlick.width
                    // the whole box takes the click, not just the lines written so far
                    height: Math.max(implicitHeight, notesFlick.height)
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryText
                    font.family: Config.s.font
                    font.pixelSize: 12
                    // follow the tab; typing writes back (the saved copy follows a moment later)
                    readonly property string saved: root.tab?.notes ?? ""
                    onSavedChanged: if (text !== saved) text = saved
                    Component.onCompleted: text = saved
                    onTextChanged: if (root.tab && text !== root.tab.notes) root.editTab(tb => tb.notes = text)
                    onCursorRectangleChanged: {
                        // keep the caret in view while typing
                        if (cursorRectangle.y < notesFlick.contentY)
                            notesFlick.contentY = cursorRectangle.y;
                        else if (cursorRectangle.y + cursorRectangle.height > notesFlick.contentY + notesFlick.height)
                            notesFlick.contentY = cursorRectangle.y + cursorRectangle.height - notesFlick.height;
                    }
                    Keys.onEscapePressed: focus = false
                    Txt {
                        visible: !notes.text && !notes.activeFocus
                        text: "Write anything…"
                        font.pixelSize: 12
                        color: Theme.subtext
                    }
                }
            }
        }
    }

    component TabPill: Rectangle {
        id: pill
        required property var modelData
        required property int index
        readonly property bool on: index === root.current
        property bool renaming: false
        height: 28
        width: Math.min(150, (renaming ? 110 : pillTxt.implicitWidth) + 22 + (closeBtn.visible ? 18 : 0))
        radius: 14
        color: on ? Theme.primary : (pillMa.containsMouse ? Theme.containerHigh : Theme.container)
        Behavior on color { CAnim {} }
        MouseArea {
            id: pillMa
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            cursorShape: Qt.PointingHandCursor
            onClicked: m => m.button === Qt.MiddleButton ? root.closeTab(pill.index) : (root.current = pill.index)
            onDoubleClicked: {
                pill.renaming = true;
                nameIn.text = pill.modelData.name;
                nameIn.selectAll();
                nameIn.forceActiveFocus();
            }
        }
        Txt {
            id: pillTxt
            visible: !pill.renaming
            anchors.left: parent.left
            anchors.leftMargin: 11
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, 128 - (closeBtn.visible ? 18 : 0))
            text: pill.modelData.name
            font.pixelSize: 12
            font.weight: pill.on ? Font.DemiBold : Font.Medium
            color: pill.on ? Theme.primaryText : Theme.text
        }
        TextInput {
            SoftType {}
            id: nameIn
            visible: pill.renaming
            anchors.left: parent.left
            anchors.leftMargin: 11
            anchors.right: parent.right
            anchors.rightMargin: 11
            anchors.verticalCenter: parent.verticalCenter
            color: pill.on ? Theme.primaryText : Theme.text
            font.family: Config.s.font
            font.pixelSize: 12
            maximumLength: 40
            clip: true
            Keys.onReturnPressed: {
                root.renameTab(pill.index, text);
                pill.renaming = false;
            }
            Keys.onEscapePressed: pill.renaming = false
            onActiveFocusChanged: if (!activeFocus && pill.renaming) {
                root.renameTab(pill.index, text);
                pill.renaming = false;
            }
        }
        Icon {
            id: closeBtn
            visible: root.tabs.length > 1 && !pill.renaming && (pill.on || pillMa.containsMouse)
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: "close"
            size: 12
            color: pill.on ? Theme.primaryText : Theme.subtext
            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: root.closeTab(pill.index) }
        }
    }

    component TaskRow: Rectangle {
        id: row
        required property var modelData
        property bool editing: false
        width: ListView.view.width
        height: Math.max(32, rowTxt.implicitHeight + 12)
        radius: 10
        color: rowMa.containsMouse ? Theme.container : "transparent"
        Behavior on color { CAnim {} }
        MouseArea {
            id: rowMa
            anchors.fill: parent
            hoverEnabled: true
            onDoubleClicked: {
                row.editing = true;
                editIn.text = row.modelData.text;
                editIn.forceActiveFocus();
            }
        }
        Rectangle {
            id: tick
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 18; height: 18; radius: 9
            color: row.modelData.done ? Theme.primary : "transparent"
            border.width: row.modelData.done ? 0 : 1.5
            border.color: tickMa.containsMouse ? Theme.primary : Theme.subtext
            Behavior on color { CAnim {} }
            Icon { anchors.centerIn: parent; visible: row.modelData.done; text: "check"; size: 12; color: Theme.primaryText }
            MouseArea {
                id: tickMa
                anchors.fill: parent
                anchors.margins: -5
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.setItem(row.modelData.id, { done: !row.modelData.done })
            }
        }
        Txt {
            id: rowTxt
            visible: !row.editing
            anchors.left: tick.right
            anchors.leftMargin: 10
            anchors.right: del.left
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            text: row.modelData.text
            wrapMode: Text.Wrap
            elide: Text.ElideNone
            font.pixelSize: 13
            font.strikeout: row.modelData.done
            color: row.modelData.done ? Theme.subtext : Theme.text
        }
        TextInput {
            SoftType {}
            id: editIn
            visible: row.editing
            anchors.left: tick.right
            anchors.leftMargin: 10
            anchors.right: del.left
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.text
            font.family: Config.s.font
            font.pixelSize: 13
            clip: true
            Keys.onReturnPressed: {
                if (text.trim())
                    root.setItem(row.modelData.id, { text: text.trim() });
                row.editing = false;
            }
            Keys.onEscapePressed: row.editing = false
            onActiveFocusChanged: if (!activeFocus) row.editing = false
        }
        Icon {
            id: del
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            visible: rowMa.containsMouse || delMa.containsMouse
            text: "close"
            size: 14
            color: delMa.containsMouse ? Theme.error : Theme.subtext
            MouseArea { id: delMa; anchors.fill: parent; anchors.margins: -5; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.removeItem(row.modelData.id) }
        }
    }

    component Field: Rectangle {
        id: f
        property alias text: ti.text
        property alias input: ti
        property string hint
        signal accepted()
        signal cancel()
        implicitHeight: 32
        radius: 10
        color: Theme.containerHigh
        TextInput {
            SoftType {}
            id: ti
            anchors.fill: parent
            anchors.leftMargin: 10; anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.family: Config.s.font
            font.pixelSize: 13
            maximumLength: 300
            clip: true
            Keys.onReturnPressed: f.accepted()
            Keys.onEscapePressed: f.cancel()
            Txt { text: f.hint; color: Theme.subtext; visible: !ti.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
        }
    }
}
