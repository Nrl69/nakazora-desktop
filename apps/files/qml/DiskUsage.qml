pragma ComponentBehavior: Bound
import QtQuick

// Disk usage (folder right-click → Disk usage): what takes the space under a folder, biggest first beside a treemap
// (click a folder in either to go into it), and a duplicate finder whose extra copies go to the recycle bin only.
// Reading happens on Usage's thread; Esc or a click outside closes (and stops the reading).
Item {
    id: root
    anchors.fill: parent
    z: 150
    visible: opened
    property Item focusReturn
    property bool opened: false
    property string scanRoot: ""        // the folder the scan began at
    property string current: ""    // the folder shown
    property var info: ({})        // Usage.folder(current)
    property string mode: "sizes"  // or "duplicates"
    property string progressText: ""
    property string errorText: ""
    // duplicates: groups from the search, which copies go (path → true), the rows shown
    property var groups: []
    property var marked: ({})
    property var dupRows: []
    property real wasted: -1
    property string trashTicket: ""
    property string note: ""
    signal trashRequested(var urls)

    readonly property var tints: ["#4f7fc9", "#3f9f8f", "#a8794a", "#8a6bbf", "#b8606a", "#5f9a52", "#6f7f99", "#b0924a"]

    function open(path) {
        scanRoot = path
        current = path
        info = ({})
        mode = "sizes"
        errorText = ""
        groups = []
        dupRows = []
        wasted = -1
        note = ""
        progressText = qsTr("Reading…")
        opened = true
        forceActiveFocus()
        Usage.scan(path)
    }
    function close() {
        Usage.cancel()
        opened = false
        info = ({})
        groups = []
        dupRows = []
        if (focusReturn) focusReturn.forceActiveFocus()
    }
    function go(path) {
        const f = Usage.folder(path)
        if (f.path === undefined) return
        current = path
        info = f
    }
    function startDuplicates() {
        mode = "duplicates"
        groups = []
        dupRows = []
        wasted = -1
        note = ""
        progressText = qsTr("Looking at files…")
        Usage.findDuplicates(scanRoot)
    }
    // every copy but the newest goes, unless chosen otherwise
    function rebuildRows() {
        const rows = []
        for (let g = 0; g < groups.length; ++g) {
            const files = groups[g].files
            if (files.length < 2) continue
            rows.push({ head: true, g: g, size: groups[g].size, count: files.length })
            for (let i = 0; i < files.length; ++i)
                rows.push({ head: false, g: g, i: i, path: files[i].path, mtime: files[i].mtime })
        }
        dupRows = rows
    }
    function toggleMark(g, path) {
        const m = Object.assign({}, marked)
        if (m[path]) {
            delete m[path]
        } else {
            // never every copy of a group: one always stays
            const left = groups[g].files.filter(f => !m[f.path] && f.path !== path)
            if (left.length === 0) { note = qsTr("One copy always stays."); return }
            m[path] = true
        }
        marked = m
        note = ""
    }
    readonly property int markedCount: Object.keys(marked).length
    function trashMarked() {
        const items = []
        for (const g of groups) {
            const keep = g.files.find(f => !marked[f.path])
            if (!keep) continue
            for (const f of g.files)
                if (marked[f.path])
                    items.push({ path: f.path, size: g.size, mtime: f.mtime, keep: keep.path, keepMtime: keep.mtime })
        }
        if (items.length === 0) return
        trashTicket = Date.now() + "-" + Math.random()
        note = qsTr("Checking the files again…")
        Usage.checkBeforeTrash(items, trashTicket)
    }

    Connections {
        target: Usage
        function onScanProgress(files, bytes) { root.progressText = qsTr("Reading…  %1 files · %2").arg(files.toLocaleString(Qt.locale(), "f", 0)).arg(Opener.formatSize(bytes)) }
        function onScanDone(path, error) {
            if (path !== root.scanRoot) return
            root.progressText = ""
            root.errorText = error
            if (error === "") root.go(root.scanRoot)
        }
        function onDuplicateProgress(stage, done, total) {
            root.progressText = total > 0 ? qsTr("%1…  %2 of %3").arg(stage).arg(done).arg(total) : qsTr("%1…  %2").arg(stage).arg(done)
        }
        function onDuplicatesDone(path, groups, wasted, error) {
            if (path !== root.scanRoot) return
            root.progressText = ""
            root.groups = groups
            root.wasted = wasted
            const m = {}
            for (const g of groups)
                for (let i = 1; i < g.files.length; ++i)
                    m[g.files[i].path] = true
            root.marked = m
            root.rebuildRows()
        }
        function onTrashChecked(ticket, urls, leftOut) {
            if (ticket !== root.trashTicket) return
            if (urls.length > 0) root.trashRequested(urls)
            const gone = {}
            for (const u of urls) gone[decodeURIComponent(u.toString().replace(/^file:\/\//, ""))] = true
            root.groups = root.groups.map(g => ({ size: g.size, files: g.files.filter(f => !gone[f.path]) })).filter(g => g.files.length > 1)
            const m = Object.assign({}, root.marked)
            for (const p in gone) delete m[p]
            root.marked = m
            root.rebuildRows()
            root.note = leftOut > 0 ? qsTr("%1 moved to the bin; %2 left alone because they changed since the search.").arg(urls.length).arg(leftOut)
                                    : qsTr("%1 moved to the bin.").arg(urls.length)
        }
    }

    Keys.onPressed: e => {
        e.accepted = true
        if (e.key === Qt.Key_Escape) root.close()
        else if (e.key === Qt.Key_Backspace && root.mode === "sizes" && root.info.parent) root.go(root.info.parent)
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onPressed: root.close()
        onWheel: w => w.accepted = true
        Rectangle { anchors.fill: parent; color: Theme.dim }
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.round(parent.width * 0.9)
        height: Math.round(parent.height * 0.9)
        radius: 12
        color: Theme.menuBg
        border.color: Theme.line
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onWheel: w => w.accepted = true }

        // ---- top: where, mode, close
        Row {
            id: bar
            x: 14; y: 12
            spacing: 6
            Btn { icon: "go-up"; enabled: root.mode === "sizes" && !!root.info.parent; onClicked: root.go(root.info.parent) }
            Btn { label: qsTr("Sizes"); active: root.mode === "sizes"; onClicked: root.mode = "sizes" }
            Btn { label: qsTr("Duplicates"); active: root.mode === "duplicates"; enabled: !Usage.busy || root.mode === "duplicates"
                  onClicked: if (root.groups.length === 0 && root.wasted < 0) root.startDuplicates(); else root.mode = "duplicates" }
            Btn { label: qsTr("Stop"); visible: Usage.busy; onClicked: { Usage.cancel(); root.progressText = qsTr("Stopped") } }
        }
        Btn { anchors.right: parent.right; anchors.rightMargin: 14; y: 12; icon: "window-close"; onClicked: root.close() }
        Text {
            id: where
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 16; anchors.rightMargin: 16
            y: 50
            elide: Text.ElideMiddle
            color: Theme.text
            font.family: Theme.font; font.pixelSize: 14; font.weight: Font.Medium
            text: root.mode === "sizes" ? (root.current + (root.info.size !== undefined ? "   ·   " + Opener.formatSize(root.info.size) + "   ·   " + qsTr("%1 files").arg(root.info.files) : ""))
                                        : (root.wasted >= 0 ? qsTr("%1 groups of copies   ·   %2 can be freed").arg(root.groups.length).arg(Opener.formatSize(root.wasted)) : root.scanRoot)
        }
        Text {
            id: status
            anchors.left: where.left; anchors.right: where.right
            anchors.top: where.bottom; anchors.topMargin: 4
            elide: Text.ElideRight
            color: root.errorText !== "" ? Theme.danger : Theme.textDim
            font.family: Theme.font; font.pixelSize: 12
            text: root.errorText !== "" ? root.errorText : (root.progressText !== "" ? root.progressText : root.note)
        }

        Item {
            id: body
            anchors.fill: parent
            anchors.margins: 14
            anchors.topMargin: 96

            // ---- sizes: list (biggest first) beside the treemap
            Item {
                anchors.fill: parent
                visible: root.mode === "sizes"
                ListView {
                    id: list
                    width: Math.round(parent.width * 0.4)
                    height: parent.height
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.info.items ?? []
                    delegate: Rectangle {
                        id: entry
                        required property var modelData
                        required property int index
                        width: list.width - 14
                        height: 34
                        radius: 6
                        color: ea.containsMouse && modelData.dir ? Theme.hover : "transparent"
                        Rectangle { // share of the folder
                            x: 6; y: parent.height - 7
                            height: 3; radius: 1.5
                            width: Math.max(2, (parent.width - 12) * (root.info.size > 0 ? entry.modelData.size / root.info.size : 0))
                            color: entry.modelData.dir ? Theme.accent : Theme.textFaint
                        }
                        Icon { x: 6; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -2; px: 16
                               name: entry.modelData.dir ? "folder" : "text-x-generic" }
                        Text {
                            anchors.left: parent.left; anchors.leftMargin: 28
                            anchors.right: sizeT.left; anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -2
                            text: entry.modelData.name
                            elide: Text.ElideMiddle
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        Text {
                            id: sizeT
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -2
                            text: Opener.formatSize(entry.modelData.size)
                            color: Theme.textDim
                            font.family: Theme.font; font.pixelSize: 12
                        }
                        MouseArea { id: ea; anchors.fill: parent; hoverEnabled: true; onClicked: if (entry.modelData.dir) root.go(entry.modelData.path) }
                    }
                    Scroller { target: list }
                }
                Item {
                    id: map
                    anchors.left: list.right; anchors.leftMargin: 12
                    anchors.right: parent.right
                    height: parent.height
                    // the biggest 80 items; the rest would be slivers
                    readonly property var shown: (root.info.items ?? []).filter(i => i.size > 0).slice(0, 80)
                    readonly property var rects: width > 0 && height > 0 ? Usage.layout(shown.map(i => i.size), width, height) : []
                    Repeater {
                        model: map.rects.length
                        Rectangle {
                            id: cell
                            required property int index
                            readonly property var r: map.rects[index]
                            readonly property var it: map.shown[index]
                            x: r.x; y: r.y
                            width: Math.max(0, r.w - 2); height: Math.max(0, r.h - 2)
                            radius: 3
                            color: it.dir ? root.tints[index % root.tints.length] : Qt.rgba(0.45, 0.47, 0.52, 1)
                            opacity: ca.containsMouse ? 1 : 0.82
                            clip: true
                            Text {
                                visible: cell.width > 56 && cell.height > 20
                                x: 6; y: 4
                                width: cell.width - 12
                                text: cell.it.name + (cell.height > 38 ? "\n" + Opener.formatSize(cell.it.size) : "")
                                elide: Text.ElideRight
                                color: "#ffffff"
                                font.family: Theme.font; font.pixelSize: 12
                            }
                            MouseArea { id: ca; anchors.fill: parent; hoverEnabled: true; onClicked: if (cell.it.dir) root.go(cell.it.path) }
                        }
                    }
                }
            }

            // ---- duplicates
            Item {
                anchors.fill: parent
                visible: root.mode === "duplicates"
                Text {
                    visible: root.wasted === 0
                    anchors.centerIn: parent
                    text: qsTr("No copies found")
                    color: Theme.textDim
                    font.family: Theme.font; font.pixelSize: 14
                }
                ListView {
                    id: dupList
                    anchors.fill: parent
                    anchors.bottomMargin: 44
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.dupRows
                    delegate: Item {
                        id: drow
                        required property var modelData
                        width: dupList.width - 14
                        height: modelData.head ? 34 : 26
                        readonly property bool goes: !modelData.head && !!root.marked[modelData.path]
                        Text {
                            visible: drow.modelData.head
                            anchors.bottom: parent.bottom; anchors.bottomMargin: 6
                            text: qsTr("%1 copies of %2").arg(drow.modelData.count).arg(Opener.formatSize(drow.modelData.size))
                            color: Theme.textDim
                            font.family: Theme.font; font.pixelSize: 12; font.weight: Font.Medium
                        }
                        Rectangle { // tick box: ticked = goes to the bin
                            visible: !drow.modelData.head
                            x: 6; anchors.verticalCenter: parent.verticalCenter
                            width: 16; height: 16; radius: 4
                            color: drow.goes ? Theme.danger : "transparent"
                            border.color: drow.goes ? Theme.danger : Theme.textFaint
                            Text { anchors.centerIn: parent; visible: drow.goes; text: "✓"; color: "#ffffff"; font.pixelSize: 11 }
                        }
                        Text {
                            visible: !drow.modelData.head
                            x: 30; width: parent.width - 200
                            anchors.verticalCenter: parent.verticalCenter
                            text: drow.modelData.path ?? ""
                            elide: Text.ElideMiddle
                            color: drow.goes ? Theme.textDim : Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        Text {
                            visible: !drow.modelData.head
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: drow.goes ? qsTr("to the bin") : qsTr("stays") + "   " + Qt.formatDateTime(new Date((drow.modelData.mtime ?? 0) * 1000), "d MMM yyyy")
                            color: drow.goes ? Theme.danger : Theme.textDim
                            font.family: Theme.font; font.pixelSize: 12
                        }
                        MouseArea { anchors.fill: parent; enabled: !drow.modelData.head; onClicked: root.toggleMark(drow.modelData.g, drow.modelData.path) }
                    }
                    Scroller { target: dupList }
                }
                Btn {
                    anchors.right: parent.right; anchors.bottom: parent.bottom
                    visible: root.markedCount > 0 && !Usage.busy
                    label: qsTr("Move %1 copies to the bin").arg(root.markedCount)
                    icon: "user-trash"
                    onClicked: root.trashMarked()
                }
            }
        }
    }
}
