pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.components
import qs.services

// Clipboard history card (Super+V), like Windows' Win+V: opens at the pointer, shows what you copied
// (text and pictures), pinned entries first. Click or Enter pastes into the window you were in;
// Shift+Enter only copies. Typing searches. The window exists only while open (services/Clipboard.qml
// has the data).
Scope {
    id: root

    property bool alive: false
    Connections {
        target: Clipboard
        function onOpenChanged() {
            if (Clipboard.open)
                root.alive = true;
        }
    }
    Connections {
        target: Panels
        function onClipRequested() { Clipboard.toggle(); }
        // another panel opened: the card goes away
        function onOpenChanged() {
            if (Panels.open !== "")
                Clipboard.close();
        }
    }

    LazyLoader {
        active: root.alive

        PanelWindow {
            id: w
            // the screen with the pointer
            screen: Quickshell.screens.find(s => Clipboard.at.x >= s.x && Clipboard.at.x < s.x + s.width && Clipboard.at.y >= s.y && Clipboard.at.y < s.y + s.height) ?? Quickshell.screens[0]
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "island-clip"
            // given back the moment it closes, so the paste lands in the window you were in
            WlrLayershell.keyboardFocus: Clipboard.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            // 0 = hidden, 1 = shown
            property real t: 0
            Component.onCompleted: t = Qt.binding(() => Clipboard.open ? 1 : 0)
            Behavior on t { NumberAnimation { duration: Config.animations ? (Clipboard.open ? 150 : 100) : 0; easing.type: Easing.OutCubic } }
            onTChanged: if (t <= 0 && !Clipboard.open) root.alive = false

            readonly property int cardW: 380
            readonly property int cardH: Math.min(560, height - 24)

            // pinned first, then the history; `query` filters both
            property string query: ""
            function rebuild(): void {
                const q = query.trim().toLowerCase();
                const hit = e => !q || (e.kind === "text" ? e.text.toLowerCase().includes(q) : "picture image".includes(q));
                rows.clear();
                for (const p of Clipboard.pins) {
                    if (hit(p))
                        rows.append({ key: p.key, cid: "", kind: p.kind, body: p.text, w: p.w, h: p.h, mime: p.mime, pinned: true });
                }
                for (const e of Clipboard.items) {
                    if (hit(e) && !Clipboard.isPinned(e))
                        rows.append({ key: "", cid: e.id, kind: e.kind, body: e.text, w: e.w, h: e.h, mime: e.mime, pinned: false });
                }
                list.currentIndex = rows.count ? 0 : -1;
                list.positionViewAtBeginning();
            }
            function entry(i: int): var {
                if (i < 0 || i >= rows.count)
                    return null;
                const r = rows.get(i);
                return { key: r.key, id: r.cid, kind: r.kind, text: r.body, w: r.w, h: r.h, mime: r.mime };
            }
            function use(i: int, paste: bool): void {
                const e = entry(i);
                if (e)
                    Clipboard.use(e, paste);
            }
            function removeAt(i: int): void {
                const e = entry(i);
                if (!e)
                    return;
                Clipboard.remove(e);
                rows.remove(i);
                list.currentIndex = Math.min(i, rows.count - 1);
            }
            function togglePin(i: int): void {
                const e = entry(i);
                if (!e)
                    return;
                if (e.key)
                    Clipboard.unpin(e);
                else
                    Clipboard.pin(e);
            }
            ListModel { id: rows }
            Connections {
                target: Clipboard
                function onListed() { w.rebuild(); }
                function onPinsChanged() { w.rebuild(); }
            }
            onQueryChanged: rebuild()

            // a click outside closes it
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onPressed: Clipboard.close()
            }

            Rectangle {
                id: card
                // at the pointer, kept on the screen (above the pointer when there's no room below)
                readonly property real px: Clipboard.at.x - (w.screen?.x ?? 0)
                readonly property real py: Clipboard.at.y - (w.screen?.y ?? 0)
                x: Math.round(Math.max(12, Math.min(w.width - width - 12, px + 10)))
                y: Math.round(py + 10 + height <= w.height - 12 ? py + 10 : Math.max(12, Math.min(w.height - height - 12, py - 10 - height)))
                width: w.cardW
                height: w.cardH
                radius: Math.min(Config.s.rounding, 18)
                color: Theme.island
                border.width: 1
                border.color: Qt.alpha(Theme.text, 0.09)
                opacity: w.t
                scale: 0.96 + 0.04 * w.t
                transformOrigin: Item.TopLeft
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }   // clicks on the card don't close it

                // title + clear all
                Item {
                    id: head
                    x: 16
                    y: 10
                    width: parent.width - 32
                    height: 30
                    Txt {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Clipboard"
                        font.pixelSize: 15
                        font.weight: 600
                    }
                    Rectangle {
                        id: clearBtn
                        visible: Clipboard.items.length > 0
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: clearText.implicitWidth + 20
                        height: 26
                        radius: 13
                        color: clearArea.containsMouse ? Theme.containerHigh : Theme.container
                        Behavior on color { CAnim {} }
                        Txt {
                            id: clearText
                            anchors.centerIn: parent
                            text: "Clear all"
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: clearArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Clipboard.clear()
                        }
                    }
                }

                // search (always has the keyboard)
                Rectangle {
                    id: searchBox
                    x: 12
                    y: head.y + head.height + 6
                    width: parent.width - 24
                    height: 34
                    radius: 17
                    color: Theme.container
                    Icon {
                        id: searchIcon
                        x: 11
                        anchors.verticalCenter: parent.verticalCenter
                        text: "search"
                        size: 16
                        color: Theme.subtext
                    }
                    TextInput {
                        SoftType {}
                        id: search
                        anchors.left: searchIcon.right
                        anchors.leftMargin: 8
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        focus: true
                        clip: true
                        color: Theme.text
                        selectionColor: Theme.primary
                        font.family: Config.s.font
                        font.pixelSize: 13
                        Component.onCompleted: forceActiveFocus()
                        onTextChanged: w.query = text
                        Keys.onDownPressed: list.incrementCurrentIndex()
                        Keys.onUpPressed: list.decrementCurrentIndex()
                        Keys.onPressed: e => {
                            const ctrl = e.modifiers & Qt.ControlModifier;
                            e.accepted = true;
                            if (e.key === Qt.Key_Escape) {
                                if (text)
                                    text = "";
                                else
                                    Clipboard.close();
                            } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                                w.use(list.currentIndex, !(e.modifiers & Qt.ShiftModifier));
                            else if (e.key === Qt.Key_Delete && cursorPosition === length)
                                w.removeAt(list.currentIndex);
                            else if (ctrl && e.key === Qt.Key_P)
                                w.togglePin(list.currentIndex);
                            else if (e.key === Qt.Key_PageDown)
                                list.currentIndex = Math.min(rows.count - 1, list.currentIndex + 4);
                            else if (e.key === Qt.Key_PageUp)
                                list.currentIndex = Math.max(0, list.currentIndex - 4);
                            else
                                e.accepted = false;
                        }
                        Txt {
                            text: "Search"
                            color: Theme.subtext
                            visible: !search.text
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }

                ListView {
                    id: list
                    x: 12
                    y: searchBox.y + searchBox.height + 10
                    width: parent.width - 24
                    height: hint.y - y - 8
                    clip: true
                    spacing: 8
                    model: rows
                    boundsBehavior: Flickable.StopAtBounds
                    highlightMoveDuration: 0
                    // rows just outside stay alive, so wheel scrolling doesn't build and drop them at the edge
                    cacheBuffer: 300
                    delegate: ClipCard {
                        width: list.width
                        current: ListView.isCurrentItem
                        onUsed: paste => w.use(index, paste)
                        onRemoved: w.removeAt(index)
                        onPinToggled: w.togglePin(index)
                        // the mouse only marks the row: the list stays where it is (selecting a half-visible
                        // row would scroll it into view, and the whole list would jump under the mouse)
                        onHovered: {
                            const at = list.contentY;
                            list.currentIndex = index;
                            list.contentY = at;
                        }
                    }
                }
                // the wheel: 320 px a notch (the list's own wheel step is about a third of a picture row),
                // glided so the eye can follow. Sits over the list and takes only the wheel: clicks and
                // hovering still reach the rows.
                MouseArea {
                    anchors.fill: list
                    acceptedButtons: Qt.NoButton
                    onWheel: e => {
                        const step = e.pixelDelta.y !== 0 ? e.pixelDelta.y * 3.3 : e.angleDelta.y / 120 * 320;
                        const from = glide.running ? glide.to : list.contentY;
                        const end = list.originY + Math.max(0, list.contentHeight - list.height);
                        glide.to = Math.max(list.originY, Math.min(end, from - step));
                        glide.restart();
                    }
                }
                NumberAnimation {
                    id: glide
                    target: list
                    property: "contentY"
                    duration: Config.animations ? 140 : 0
                    easing.type: Easing.OutCubic
                }
                Txt {
                    visible: rows.count === 0
                    anchors.centerIn: list
                    width: list.width - 40
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    color: Theme.subtext
                    text: w.query ? "Nothing matches" : "Nothing here yet.\nWhat you copy shows up here."
                }
                Txt {
                    id: hint
                    x: 16
                    y: parent.height - height - 10
                    width: parent.width - 32
                    horizontalAlignment: Text.AlignHCenter
                    color: Theme.subtext
                    font.pixelSize: 11
                    text: "Enter paste  ·  Shift+Enter copy  ·  Del remove  ·  Ctrl+P pin"
                }
            }
        }
    }
}
