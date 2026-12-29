pragma ComponentBehavior: Bound
import QtQuick

// The full path as clickable pieces; click the empty part (or press Ctrl+L) to type a path instead.
// While typing, the folders the text could become are listed underneath: Tab completes, the arrows pick, a click goes there.
Rectangle {
    id: root
    property bool editing: false
    property Item focusReturn
    signal navigate(string text)
    signal refreshRequested

    implicitHeight: 32
    radius: 8
    color: Theme.field
    border.width: 1
    border.color: editing ? Theme.accent : "transparent"
    Behavior on border.color { ColorAnimation { duration: Theme.ms(140) } }

    function startEdit() {
        editing = true
        input.text = Dir.path
        input.forceActiveFocus()
        input.selectAll()
    }
    // the list of suggestions (Browser needs it: a click on it is not a click away from the bar)
    property alias popup: popup
    property var hits: []
    property int pick: -1
    onEditingChanged: if (!editing) { hits = []; pick = -1 }
    function suggest() { Opener.requestCompletions(input.text, Dir.showHidden) }
    function complete(path) {
        input.text = path
        input.cursorPosition = path.length
        suggest()   // what is inside that folder comes next
    }
    Connections {
        target: Opener
        function onCompletionsReady(typed, paths) {
            if (!root.editing || typed !== input.text) return   // an answer to older text (or to another window)
            root.hits = paths
            root.pick = -1
        }
    }
    function stopEdit() {
        editing = false
        if (focusReturn)
            focusReturn.forceActiveFocus()
    }

    readonly property var segs: {
        if (Dir.isTrash)
            return [{ name: qsTr("Recycle bin"), url: Dir.url, root: false }]
        if (!Dir.isLocal)
            return [{ name: Dir.path, url: Dir.url, root: false }]
        const parts = Dir.path.split("/").filter(p => p.length > 0)
        const out = [{ name: "/", url: Dir.fromUserInput("/"), root: true }]
        let acc = ""
        for (const p of parts) {
            acc += "/" + p
            out.push({ name: p, url: Dir.fromUserInput(acc), root: false })
        }
        return out
    }

    // empty part of the bar: start typing
    MouseArea {
        anchors.fill: parent
        visible: !root.editing
        onClicked: root.startEdit()
    }

    Item {
        id: crumbs
        opacity: root.editing ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.ms(140) } }
        visible: opacity > 0.01
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 42
        clip: true
        Row {
            id: row
            height: parent.height
            // long paths: keep the end (the current folder) in view
            x: Math.min(0, crumbs.width - width)
            spacing: 0
            Icon { name: Dir.isTrash ? "user-trash" : "folder"; px: 16; anchors.verticalCenter: parent.verticalCenter; opacity: 0.85 }
            Item { width: 6; height: 1 }
            Repeater {
                model: root.segs
                delegate: Row {
                    id: seg
                    required property var modelData
                    required property int index
                    height: row.height
                    Text {
                        visible: seg.index > 0 && !(seg.index === 1 && root.segs[0].root)
                        anchors.verticalCenter: parent.verticalCenter
                        text: "›"
                        color: Theme.textFaint
                        font.family: Theme.font; font.pixelSize: 14
                        leftPadding: 2; rightPadding: 2
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        height: 24
                        width: label.implicitWidth + 12
                        radius: 5
                        color: drop.containsDrag ? Qt.rgba(1, 1, 1, 0.3) : (hover.containsMouse ? Theme.hover : "transparent")
                        Text {
                            id: label
                            anchors.centerIn: parent
                            text: seg.modelData.name
                            color: seg.index === root.segs.length - 1 ? "#ffffff" : Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        MouseArea {
                            id: hover
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: Dir.open(seg.modelData.url)
                        }
                        DropArea {
                            id: drop
                            anchors.fill: parent
                            keys: ["text/uri-list"]
                            onDropped: d => {
                                if (d.hasUrls) {
                                    Ops.drop(d.urls, seg.modelData.url, Theme.dropModifiers(d))
                                    d.accept(Qt.CopyAction)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // refresh (F5): spins while the folder is being read
    Rectangle {
        visible: !root.editing
        anchors.right: parent.right
        anchors.rightMargin: 4
        anchors.verticalCenter: parent.verticalCenter
        width: 28; height: 26; radius: 6
        color: refreshArea.pressed ? Theme.press : (refreshArea.containsMouse ? Theme.hover : "transparent")
        Icon {
            id: refreshIcon
            anchors.centerIn: parent
            name: "view-refresh"; px: 15; tint: "!e6e7ea"
            RotationAnimator on rotation { running: Dir.loading && Theme.animOn; from: 0; to: 360; duration: 700; loops: Animation.Infinite; onRunningChanged: if (!running) refreshIcon.rotation = 0 }
        }
        MouseArea { id: refreshArea; anchors.fill: parent; hoverEnabled: true; onClicked: root.refreshRequested() }
    }

    TextInput {
        SoftType {}
        id: input
        opacity: root.editing ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.ms(140) } }
        visible: opacity > 0.01
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        verticalAlignment: TextInput.AlignVCenter
        color: Theme.text
        selectionColor: Theme.selectionLine
        font.family: Theme.font
        font.pixelSize: 13
        selectByMouse: true
        clip: true
        onTextEdited: root.suggest()
        Keys.onEscapePressed: { if (root.hits.length > 0) root.hits = []; else root.stopEdit() }
        Keys.onReturnPressed: accept()
        Keys.onEnterPressed: accept()
        Keys.onDownPressed: if (root.hits.length > 0) root.pick = (root.pick + 1) % root.hits.length
        Keys.onUpPressed: if (root.hits.length > 0) root.pick = (root.pick + root.hits.length - 1) % root.hits.length
        Keys.onTabPressed: if (root.hits.length > 0) root.complete(root.hits[Math.max(0, root.pick)])
        function accept() {
            root.navigate(root.pick >= 0 ? root.hits[root.pick] : text)
            root.stopEdit()
        }
        onActiveFocusChanged: if (!activeFocus && root.editing) root.editing = false
    }

    Rectangle {
        id: popup
        visible: root.editing && root.hits.length > 0
        y: root.height + 4
        width: root.width
        height: root.hits.length * 30 + 8
        radius: 8
        color: Theme.menuBg
        border.color: Theme.line
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: w => w.accepted = true }   // nothing behind it gets the click
        Column {
            x: 4; y: 4
            width: parent.width - 8
            Repeater {
                model: root.hits
                delegate: Rectangle {
                    id: hit
                    required property string modelData
                    required property int index
                    width: parent.width
                    height: 30
                    radius: 6
                    color: index === root.pick ? Theme.selection : (hitArea.containsMouse ? Theme.hover : "transparent")
                    border.width: index === root.pick ? 1 : 0; border.color: Theme.selectionLine
                    Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: "folder"; px: 16 }
                    Text {
                        x: 32
                        width: parent.width - 40
                        anchors.verticalCenter: parent.verticalCenter
                        text: hit.modelData
                        elide: Text.ElideMiddle
                        color: Theme.text
                        font.family: Theme.font; font.pixelSize: 13
                    }
                    MouseArea {
                        id: hitArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: { root.navigate(hit.modelData); root.stopEdit() }
                    }
                }
            }
        }
    }
}
