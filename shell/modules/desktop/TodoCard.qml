pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.components

// To-do lists and notes, in tabs. A list has tasks and a box for notes under them, which grows while it is written
// in; a note is one large page. Saved to todos.json in the state dir:
// { tabs: [{ id, name, kind, items: [{ id, text, done }], notes }], current }      kind: "list" or "note"
// Every tab has items and notes, whatever its kind: older versions of the shell read the same file.
// Enter adds a task, the circle ticks it, a click on its text edits it, the grip moves it. A double click renames a
// tab. What was removed can be brought back for a few seconds.
Item {
    id: root

    property var tabs: []
    property int current: 0
    property bool loaded: false
    readonly property var tab: tabs[Math.min(current, tabs.length - 1)] ?? null
    readonly property bool isNote: tab?.kind === "note"
    readonly property var items: tab?.items ?? []
    readonly property int doneCount: items.filter(i => i.done).length

    // for Widgets.qml: the field that is being written in, and what a click beside it does. (By `focus`, which a field
    // has as soon as it is clicked; `activeFocus` comes with the keyboard.)
    property Item editor: null       // the open editor of a task or a tab's name, with end(keep)
    readonly property Item writing: addIn.focus ? addIn : notes.focus ? notes : editor
    readonly property bool menuOpen: addMenu.open
    function leave(): void {
        addMenu.open = false;
        addIn.focus = false;
        notes.focus = false;
        editor?.end(true);
    }

    // ── the saved lists ──
    property real lastId: 0
    function newId(): real {
        lastId = Math.max(Date.now(), lastId + 1);
        return lastId;
    }
    // every change replaces the array (so the bindings see it) and is saved a moment later
    function setTabs(t: var): void {
        tabs = t;
        saveTimer.start();
    }
    function editTab(id: real, fn: var): void {
        setTabs(tabs.map(t => {
            if (t.id !== id)
                return t;
            const copy = Object.assign({}, t);
            fn(copy);
            return copy;
        }));
    }
    function addTab(kind: string): void {
        const base = kind === "note" ? "Note" : "List";
        let n = 1;
        while (tabs.some(t => t.name === base + " " + n))
            n++;
        setTabs(tabs.concat([{ id: newId(), name: base + " " + n, kind: kind, items: [], notes: "" }]));
        current = tabs.length - 1;
        renameNew.restart();
    }
    function closeTab(i: int): void {
        const gone = tabs[i];
        if (tabs.length <= 1 || !gone)
            return;
        if (gone.items.length || gone.notes)
            offerUndo("“" + gone.name + "” removed", () => {
                const t = root.tabs.slice();
                t.splice(i, 0, gone);
                root.setTabs(t);
                root.current = Math.min(i, t.length - 1);
            });
        const next = current > i || (current === i && i === tabs.length - 1) ? current - 1 : current;
        setTabs(tabs.filter((_, k) => k !== i));
        current = next;
    }
    function renameTab(id: real, name: string): void {
        if (name.trim())
            editTab(id, t => t.name = name.trim());
    }
    // several lines at once (pasted) become several tasks
    function addItems(text: string): void {
        const lines = text.split(/[\r\n\u2028\u2029]+/).map(s => s.trim()).filter(s => s);
        if (!lines.length)
            return;
        editTab(tab.id, t => t.items = t.items.concat(lines.map(s => ({ id: newId(), text: s, done: false }))));
        Qt.callLater(() => list.show(openCount - 1));
    }
    function setItem(id: real, change: var): void {
        editTab(tab.id, t => t.items = t.items.map(it => it.id === id ? Object.assign({}, it, change) : it));
    }
    function tick(id: real): void {
        const done = !byId[id].done;
        if (done) {
            settling = settling.concat([id]);
            settle.restart();
        }
        setItem(id, { done: done });
    }
    // take out the tasks for which `gone` is true; undo puts each back in its place
    function removeItems(gone: var, label: string): void {
        const id = tab.id, taken = items.map((it, i) => ({ it: it, i: i })).filter(x => gone(x.it));
        if (!taken.length)
            return;
        offerUndo(label, () => root.editTab(id, t => {
            const list = t.items.slice();
            for (const x of taken)
                list.splice(Math.min(x.i, list.length), 0, x.it);
            t.items = list;
        }));
        editTab(id, t => t.items = t.items.filter(it => !gone(it)));
    }
    // put task `id` in the place of task `other`
    function moveItem(id: real, other: real): void {
        editTab(tab.id, t => {
            const list = t.items.slice();
            const from = list.findIndex(it => it.id === id), to = list.findIndex(it => it.id === other);
            if (from < 0 || to < 0)
                return;
            list.splice(to, 0, list.splice(from, 1)[0]);
            t.items = list;
        });
    }

    // ── undo ──
    property var undo: null      // { text, back() }
    function offerUndo(text: string, back: var): void {
        undo = { text: text, back: back };
        undoTimer.restart();
    }
    Timer { id: undoTimer; interval: 7000; onTriggered: root.undo = null }

    // ── the rows of the list: open tasks, a line that folds the done ones, the done ones ──
    // The model holds ids only, so a changed task keeps its row (and the row its animations and open editor).
    property bool showDone: false
    property var settling: []    // ticked a moment ago: they stay in their place long enough to see the tick
    Timer { id: settle; interval: Config.animations ? 550 : 0; onTriggered: root.settling = [] }
    readonly property var byId: {
        const m = {};
        for (const it of items)
            m[it.id] = it;
        return m;
    }
    readonly property var openIds: items.filter(it => !it.done || settling.includes(it.id)).map(it => it.id)
    readonly property int openCount: openIds.length
    readonly property var rows: {
        const done = items.filter(it => it.done && !settling.includes(it.id)).map(it => it.id);
        return done.length ? openIds.concat([0], showDone ? done : []) : openIds;
    }

    FileView {
        id: store
        path: Quickshell.statePath("todos.json")
        atomicWrites: true
        onLoaded: {
            let d = null;
            try {
                d = JSON.parse(text());
            } catch (e) {
                console.warn("todo: todos.json can't be read, kept as todos.json.unreadable", e);
                Quickshell.execDetached(["cp", "--", store.path, store.path + ".unreadable"]);
            }
            root.start(d);
        }
        onLoadFailed: err => {
            root.start(null);
            if (err !== FileViewError.FileNotFound) {
                console.warn("todo: could not read todos.json, nothing will be saved:", FileViewError.toString(err));
                root.loaded = false;
            }
        }
    }
    function start(d: var): void {
        const t = Array.isArray(d?.tabs) ? d.tabs.map(x => Object.assign({ kind: "list", items: [], notes: "" }, x)) : [];
        tabs = t.length ? t : [{ id: newId(), name: "To-do", kind: "list", items: [], notes: "" }];
        current = Math.max(0, Math.min(d?.current ?? 0, tabs.length - 1));
        loaded = true;
    }
    function save(): void {
        store.setText(JSON.stringify({ tabs: tabs, current: current }));
    }
    Timer { id: saveTimer; interval: 800; onTriggered: if (root.loaded) root.save() }
    onCurrentChanged: if (loaded) saveTimer.start()
    // unloading (a game started) in the middle of something: keep it
    Component.onDestruction: {
        editor?.end(true);
        if (loaded && saveTimer.running)
            save();
    }

    // ── tabs ──
    Flickable {
        id: strip
        anchors { left: parent.left; right: plus.left; top: parent.top; margins: 16; rightMargin: 8 }
        height: 28
        contentWidth: tabRow.width
        clip: true
        interactive: contentWidth > width
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        function reveal(item: Item): void {
            const to = Math.max(0, Math.min(item.x, Math.max(item.x + item.width - width, contentX)));
            glide.to = Math.min(to, Math.max(0, contentWidth - width));
            glide.restart();
        }
        Anim { id: glide; target: strip; property: "contentX"; spring: false }
        // the pills that are there from the start are simply there; later ones pop in
        property bool ready: false
        Timer { running: root.loaded; interval: 100; onTriggered: strip.ready = true }
        WheelHandler {
            onWheel: e => {
                glide.stop();
                const d = Math.abs(e.angleDelta.x) > Math.abs(e.angleDelta.y) ? e.angleDelta.x : e.angleDelta.y;
                strip.contentX = Math.max(0, Math.min(strip.contentX - d / 2, strip.contentWidth - strip.width));
            }
        }
        Row {
            id: tabRow
            spacing: 6
            move: Transition { Anim { property: "x"; spring: false } }
            Repeater {
                model: ScriptModel { values: root.tabs.map(t => t.id) }
                TabPill {}
            }
        }
    }
    IconButton {
        id: plus
        anchors { right: parent.right; top: parent.top; margins: 16 }
        icon: "add"
        size: 28
        iconSize: 15
        onClicked: addMenu.open = !addMenu.open
        rotation: addMenu.open ? 45 : 0
        Behavior on rotation { Anim {} }
    }

    // ── tasks ──
    // on a low screen the notes under a list give way to its tasks
    readonly property bool roomForNotes: page.height > 230
    Item {
        id: page
        anchors { left: parent.left; right: parent.right; top: strip.bottom; bottom: parent.bottom; margins: 16; topMargin: 12 }

        // another tab comes in from the side it is on
        property real slide: 0
        property int shownTab: 0
        Connections {
            target: root
            function onCurrentChanged() {
                if (root.loaded) {
                    slideIn.from = root.current >= page.shownTab ? 1 : -1;
                    slideIn.restart();
                }
                page.shownTab = root.current;
            }
        }
        Anim { id: slideIn; target: page; property: "slide"; to: 0; spring: false }
        opacity: 1 - Math.abs(slide)
        transform: Translate { x: page.slide * 24 }

        Item {
            id: tasks
            anchors { left: parent.left; right: parent.right; top: parent.top; bottom: noteBox.top; bottomMargin: root.roomForNotes ? 30 : 0 }
            visible: !root.isNote

            Txt {
                id: leftTxt
                text: root.items.length === 0 ? "No tasks yet" : root.doneCount === root.items.length ? "All done" : (root.items.length - root.doneCount) + " left"
                font.pixelSize: 12
                color: Theme.subtext
            }
            Txt {
                anchors.right: parent.right
                visible: root.doneCount > 0
                text: root.doneCount + " of " + root.items.length + " done"
                font.pixelSize: 12
                font.features: { "tnum": 1 }
                color: Theme.subtext
            }
            Rectangle {
                id: bar
                anchors { left: parent.left; right: parent.right; top: leftTxt.bottom; topMargin: 7 }
                height: 4
                radius: 2
                color: Qt.alpha(Theme.text, 0.1)
                Rectangle {
                    height: parent.height
                    radius: 2
                    color: Theme.primary
                    width: root.items.length ? parent.width * root.doneCount / root.items.length : 0
                    Behavior on width { Anim { spring: false } }
                }
            }

            Rectangle {
                id: addBox
                anchors { left: parent.left; right: parent.right; top: bar.bottom; topMargin: 12 }
                height: 36
                radius: 12
                color: Theme.container
                border.width: 1
                border.color: addIn.focus ? Qt.alpha(Theme.primary, 0.6) : "transparent"
                Behavior on border.color { CAnim {} }
                Icon { x: 11; anchors.verticalCenter: parent.verticalCenter; text: "add"; size: 15; color: Theme.subtext }
                TextInput {
                    SoftType {}
                    id: addIn
                    anchors.fill: parent
                    leftPadding: 35
                    rightPadding: 12
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryText
                    font.family: Config.s.font
                    font.pixelSize: 13
                    clip: true
                    Keys.onReturnPressed: { root.addItems(text); clear(); }
                    Keys.onEnterPressed: { root.addItems(text); clear(); }
                    Keys.onEscapePressed: { clear(); focus = false; }
                    Txt {
                        x: addIn.leftPadding
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !addIn.text
                        text: "Add a task"
                        color: Theme.subtext
                    }
                }
            }

            ListView {
                id: list
                anchors { left: parent.left; right: parent.right; top: addBox.bottom; topMargin: 8; bottom: parent.bottom }
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                highlightFollowsCurrentItem: false
                model: ScriptModel { values: root.rows }
                delegate: TaskRow {}
                // bring row `i` into view
                function show(i: int): void {
                    const was = contentY;
                    positionViewAtIndex(i, ListView.Contain);
                    listGlide.from = was;
                    listGlide.to = contentY;
                    if (contentY !== was)
                        listGlide.restart();
                }
                Anim { id: listGlide; target: list; property: "contentY"; spring: false }
                add: Transition {
                    enabled: slideIn.running === false
                    Anim { property: "opacity"; from: 0; to: 1; spring: false }
                    Anim { property: "scale"; from: 0.92; to: 1; spring: false }
                }
                remove: Transition {
                    enabled: slideIn.running === false
                    Anim { property: "opacity"; to: 0; spring: false; ms: Config.s.animSpeed / 2 }
                    Anim { property: "x"; to: 24; spring: false; ms: Config.s.animSpeed / 2 }
                }
                move: Transition { Anim { property: "y"; spring: false } }
                displaced: Transition {
                    Anim { property: "y"; spring: false }
                    // (a row caught halfway through coming in must still arrive)
                    Anim { properties: "opacity,scale"; to: 1; spring: false }
                }
            }
        }

        // ── notes ──
        Txt {
            anchors { left: parent.left; leftMargin: 2; bottom: noteBox.top; bottomMargin: 7 }
            visible: !root.isNote && root.roomForNotes
            text: "Notes"
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: Theme.subtext
        }
        Rectangle {
            id: noteBox
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            visible: height > 0
            height: root.isNote ? parent.height : !root.roomForNotes ? 0 : notes.focus ? Math.round(parent.height * 0.56) : 88
            Behavior on height { enabled: root.loaded && !slideIn.running; Anim { spring: false } }
            radius: 14
            color: Theme.container
            border.width: 1
            border.color: notes.focus ? Qt.alpha(Theme.primary, 0.6) : "transparent"
            Behavior on border.color { CAnim {} }
            Flickable {
                id: notesFlick
                anchors.fill: parent
                anchors.margins: 1
                contentHeight: notes.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // keep the cursor in view while typing and while the box changes its height
                function follow(): void {
                    if (!notes.focus)
                        return;
                    const r = notes.cursorRectangle;
                    if (r.y < contentY + notes.padding)
                        contentY = r.y - notes.padding;
                    else if (r.y + r.height > contentY + height - notes.padding)
                        contentY = r.y + r.height - height + notes.padding;
                }
                onHeightChanged: follow()
                TextEdit {
                    SoftType {}
                    id: notes
                    width: notesFlick.width
                    padding: 9
                    // the whole box takes the click, not just the lines written so far
                    height: Math.max(implicitHeight, notesFlick.height)
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    color: Theme.text
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryText
                    font.family: Config.s.font
                    font.pixelSize: 13
                    // follow the tab; typing writes back (the saved copy follows a moment later)
                    readonly property string saved: root.tab?.notes ?? ""
                    onSavedChanged: if (text !== saved) text = saved
                    Component.onCompleted: text = saved
                    onTextChanged: if (root.tab && text !== root.tab.notes) root.editTab(root.tab.id, t => t.notes = text)
                    onCursorRectangleChanged: notesFlick.follow()
                    Keys.onEscapePressed: focus = false
                    Txt {
                        x: notes.padding
                        y: notes.padding
                        visible: !notes.text
                        text: "Write anything"
                        color: Theme.subtext
                    }
                }
            }
        }
    }

    // ── "removed · Undo" ──
    Rectangle {
        id: undoBar
        property string label
        readonly property bool on: root.undo !== null
        onOnChanged: if (on) label = root.undo.text
        Connections {
            target: root
            function onUndoChanged() { if (root.undo) undoBar.label = root.undo.text; }
        }
        property real shown: on ? 1 : 0
        Behavior on shown { Anim { spring: false } }
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 24 }
        height: 38
        radius: 19
        opacity: shown
        visible: shown > 0
        transform: Translate { y: (1 - undoBar.shown) * 16 }
        color: Theme.containerHigh
        border.width: 1
        border.color: Qt.alpha(Theme.text, 0.1)
        MouseArea { anchors.fill: parent }
        Txt {
            anchors { left: parent.left; leftMargin: 16; right: undoTxt.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            text: undoBar.label
        }
        Txt {
            id: undoTxt
            anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
            text: "Undo"
            font.weight: Font.DemiBold
            color: undoMa.containsMouse ? Theme.text : Theme.primary
            MouseArea {
                id: undoMa
                anchors.fill: parent
                anchors.margins: -10
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    const u = root.undo;
                    root.undo = null;
                    u?.back();
                }
            }
        }
    }

    // ── what "+" adds ──
    MouseArea {
        anchors.fill: parent
        enabled: addMenu.open
        onPressed: addMenu.open = false
    }
    Rectangle {
        id: addMenu
        property bool open: false
        onOpenChanged: open ? forceActiveFocus() : (focus = false)      // for Escape
        Keys.onEscapePressed: open = false
        property real shown: open ? 1 : 0
        Behavior on shown { Anim { spring: addMenu.open } }
        anchors { right: parent.right; top: plus.bottom; rightMargin: 16; topMargin: 6 }
        width: 168
        height: choices.implicitHeight + 12
        radius: 16
        color: Theme.containerHigh
        border.width: 1
        border.color: Qt.alpha(Theme.text, 0.1)
        transformOrigin: Item.TopRight
        scale: 0.7 + 0.3 * shown
        opacity: Math.min(1, shown * 1.5)
        visible: shown > 0
        Column {
            id: choices
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
            spacing: 2
            Choice { icon: "checklist"; text: "To-do list"; kind: "list" }
            Choice { icon: "note"; text: "Note"; kind: "note" }
        }
    }
    component Choice: Rectangle {
        id: ch
        property alias icon: chIcon.text
        property alias text: chTxt.text
        property string kind
        width: parent?.width ?? 0
        height: 36
        radius: 11
        color: chMa.containsMouse ? Qt.alpha(Theme.text, 0.1) : "transparent"
        Behavior on color { CAnim {} }
        Icon { id: chIcon; x: 10; anchors.verticalCenter: parent.verticalCenter; size: 17 }
        Txt { id: chTxt; x: 38; anchors.verticalCenter: parent.verticalCenter }
        MouseArea {
            id: chMa
            anchors.fill: parent
            enabled: addMenu.open
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                addMenu.open = false;
                root.addTab(ch.kind);
            }
        }
    }

    // a new tab asks for its name first; Enter goes on to its first task or its page
    signal rename(id: real)
    Timer { id: renameNew; interval: 30; onTriggered: root.rename(root.tab.id) }
    function writeInto(): void {
        (isNote ? notes : addIn).forceActiveFocus();
    }

    component TabPill: Rectangle {
        id: pill
        required property real modelData    // the tab's id
        readonly property int place: root.tabs.findIndex(t => t.id === modelData)
        readonly property var data_: root.tabs[place] ?? null
        readonly property bool on: place === root.current
        property bool renaming: false
        onOnChanged: if (on) strip.reveal(pill)
        property real shown: strip.ready ? 0 : 1
        Component.onCompleted: shown = 1
        Behavior on shown { enabled: strip.ready; Anim {} }
        opacity: Math.min(1, shown)
        scale: 0.7 + 0.3 * shown
        height: 28
        width: Math.min(160, (pillIcon.visible ? 18 : 0) + (renaming ? Math.max(70, nameIn.contentWidth + 4) : pillTxt.implicitWidth) + 22 + (closeBtn.room ? 18 : 0))
        Behavior on width { Anim { spring: false; ms: Config.s.animSpeed / 2 } }
        radius: 14
        color: on ? Theme.primary : (pillHover.hovered ? Theme.containerHigh : Theme.container)
        Behavior on color { CAnim {} }
        function startRename(): void {
            renaming = true;
            nameIn.text = data_.name;
            nameIn.selectAll();
            nameIn.forceActiveFocus();
            root.editor = nameIn;
        }
        Connections {
            target: root
            function onRename(id: real) {
                if (id === pill.modelData) {
                    strip.reveal(pill);
                    pill.startRename();
                }
            }
        }
        HoverHandler { id: pillHover }
        MouseArea {
            anchors.fill: parent
            enabled: !pill.renaming
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            cursorShape: Qt.PointingHandCursor
            onClicked: m => m.button === Qt.MiddleButton ? root.closeTab(pill.place) : (root.current = pill.place)
            onDoubleClicked: m => { if (m.button === Qt.LeftButton) pill.startRename(); }
        }
        Icon {
            id: pillIcon
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            visible: pill.data_?.kind === "note"
            text: "note"
            size: 13
            color: pill.on ? Theme.primaryText : Theme.subtext
        }
        Txt {
            id: pillTxt
            visible: !pill.renaming
            anchors { left: parent.left; leftMargin: pillIcon.visible ? 28 : 11; right: parent.right; rightMargin: closeBtn.room ? 26 : 9; verticalCenter: parent.verticalCenter }
            text: pill.data_?.name ?? ""
            font.pixelSize: 12
            font.weight: pill.on ? Font.DemiBold : Font.Medium
            color: pill.on ? Theme.primaryText : Theme.text
        }
        TextInput {
            SoftType { ink: Theme.primaryText }
            id: nameIn
            visible: pill.renaming
            anchors { left: parent.left; leftMargin: pillIcon.visible ? 28 : 11; right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
            color: pill.on ? Theme.primaryText : Theme.text
            selectionColor: Theme.primaryText
            selectedTextColor: Theme.primary
            font.family: Config.s.font
            font.pixelSize: 12
            maximumLength: 40
            clip: true
            function end(keep: bool): void {
                if (!pill.renaming)
                    return;
                pill.renaming = false;
                root.editor = null;
                focus = false;
                if (keep)
                    root.renameTab(pill.modelData, text.replace(/\s+/g, " "));
            }
            Keys.onReturnPressed: { end(true); root.writeInto(); }
            Keys.onEnterPressed: { end(true); root.writeInto(); }
            Keys.onEscapePressed: end(false)
            onFocusChanged: if (!focus) end(true)
        }
        Icon {
            id: closeBtn
            // the room for it is kept on the chosen tab, so the others don't grow under the pointer
            readonly property bool room: root.tabs.length > 1 && !pill.renaming && pill.on
            visible: room
            anchors { right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
            text: "close"
            size: 12
            color: Theme.primaryText
            opacity: closeMa.containsMouse ? 1 : 0.6
            MouseArea { id: closeMa; anchors.fill: parent; anchors.margins: -6; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.closeTab(pill.place) }
        }
    }

    // one row: a task, or (id 0) the line that folds the done ones
    component TaskRow: Item {
        id: row
        required property real modelData
        required property int index
        readonly property bool fold: modelData === 0
        readonly property var now: root.byId[modelData] ?? null
        property var task: ({ text: "", done: false })     // what it was, while a removed row fades away
        onNowChanged: if (now) task = now
        property bool editing: false
        width: ListView.view.width
        height: fold ? 34 : Math.max(36, (editing ? editIn.implicitHeight : rowTxt.implicitHeight) + 16)
        z: grip.pressed ? 2 : 0

        function startEdit(): void {
            list.currentIndex = index;      // the list never unloads its current row
            editIn.text = task.text;
            editing = true;
            editIn.forceActiveFocus();
            editIn.cursorPosition = editIn.length;
            root.editor = editIn;
        }

        HoverHandler { id: rowHover; enabled: !row.fold }
        Rectangle {
            anchors.fill: parent
            radius: 11
            visible: !row.fold
            color: Theme.container
            opacity: grip.pressed ? 1 : rowHover.hovered || row.editing ? 0.7 : 0
            Behavior on opacity { Anim { spring: false; ms: Config.s.animSpeed / 2 } }
        }

        // ── the fold ──
        Row {
            visible: row.fold
            x: 6
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            Icon {
                text: "expand_more"
                size: 14
                color: Theme.subtext
                rotation: root.showDone ? 0 : -90
                Behavior on rotation { Anim {} }
            }
            Txt { text: root.doneCount + " done"; font.pixelSize: 12; font.weight: Font.Medium; color: foldMa.containsMouse ? Theme.text : Theme.subtext }
        }
        MouseArea { id: foldMa; anchors.fill: parent; enabled: row.fold; visible: row.fold; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.showDone = !root.showDone }
        Txt {
            visible: row.fold
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            text: "Clear"
            font.pixelSize: 12
            color: clearMa.containsMouse ? Theme.text : Theme.subtext
            MouseArea {
                id: clearMa
                anchors.fill: parent
                anchors.margins: -8
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.removeItems(it => it.done, root.doneCount === 1 ? "1 task removed" : root.doneCount + " tasks removed")
            }
        }

        // ── a task ──
        Rectangle {
            id: tick
            visible: !row.fold
            x: 6
            anchors.verticalCenter: parent.verticalCenter
            width: 19
            height: 19
            radius: 9.5
            color: row.task.done ? Theme.primary : "transparent"
            border.width: row.task.done ? 0 : 1.5
            border.color: tickMa.containsMouse ? Theme.primary : Theme.subtext
            Behavior on color { CAnim {} }
            Icon {
                anchors.centerIn: parent
                text: "check"
                size: 13
                color: Theme.primaryText
                scale: row.task.done ? 1 : 0
                visible: scale > 0
                Behavior on scale { Anim {} }
            }
            MouseArea {
                id: tickMa
                anchors.fill: parent
                anchors.margins: -7
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.tick(row.modelData)
            }
        }
        Txt {
            id: rowTxt
            visible: !row.fold && !row.editing
            anchors { left: parent.left; leftMargin: 35; right: parent.right; rightMargin: 46; verticalCenter: parent.verticalCenter }
            text: row.task.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            elide: Text.ElideNone
            font.strikeout: row.task.done
            color: row.task.done ? Theme.subtext : Theme.text
            MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.IBeamCursor; onClicked: row.startEdit() }
        }
        TextEdit {
            SoftType {}
            id: editIn
            visible: row.editing
            anchors { left: parent.left; leftMargin: 35; right: parent.right; rightMargin: 46; verticalCenter: parent.verticalCenter }
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            color: Theme.text
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.family: Config.s.font
            font.pixelSize: 13
            function end(keep: bool): void {
                if (!row.editing)
                    return;
                row.editing = false;
                root.editor = null;
                focus = false;
                const s = text.replace(/\s+/g, " ").trim();
                if (!keep || s === row.task.text)
                    return;
                if (s)
                    root.setItem(row.modelData, { text: s });
                else
                    root.removeItems(it => it.id === row.modelData, "Task removed");
            }
            Keys.onReturnPressed: end(true)
            Keys.onEnterPressed: end(true)
            Keys.onEscapePressed: end(false)
            onFocusChanged: if (!focus) end(true)
        }
        Row {
            visible: !row.fold && opacity > 0
            opacity: rowHover.hovered || grip.pressed ? 1 : 0
            Behavior on opacity { Anim { spring: false; ms: Config.s.animSpeed / 2 } }
            anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
            Item {
                width: 20
                height: 28
                visible: !row.task.done && root.openCount > 1
                Icon { anchors.centerIn: parent; text: "drag_indicator"; size: 14; color: grip.containsMouse || grip.pressed ? Theme.text : Theme.subtext }
                MouseArea {
                    id: grip
                    anchors.fill: parent
                    hoverEnabled: true
                    preventStealing: true
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    // The row takes the place of the one the pointer has passed the middle of. A short pause
                    // between two moves lets the rows arrive before they are measured again.
                    function follow(): void {
                        const y = mapToItem(list.contentItem, mouseX, mouseY).y;
                        const i = list.indexAt(1, y), other = list.itemAtIndex(i);
                        if (!other || i === row.index || i >= root.openCount)
                            return;
                        const middle = other.y + other.height / 2;
                        if (i > row.index ? y > middle : y < middle) {
                            pause.restart();
                            root.moveItem(row.modelData, other.modelData);
                        }
                    }
                    onPositionChanged: if (pressed && !pause.running) follow()
                    onReleased: follow()
                    Timer { id: pause; interval: Config.animations ? Config.s.animSpeed / 2 : 0; onTriggered: if (grip.pressed) grip.follow() }
                }
            }
            Item {
                width: 20
                height: 28
                Icon { anchors.centerIn: parent; text: "close"; size: 13; color: delMa.containsMouse ? Theme.error : Theme.subtext }
                MouseArea { id: delMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.removeItems(it => it.id === row.modelData, "Task removed") }
            }
        }
    }
}
