pragma ComponentBehavior: Bound
import QtQuick
import StarViews

// Details view: one row per item with sortable columns (Windows Explorer's default). The rows are painted by
// PaintedList (C++); this file adds the column titles and what sits on top: the mouse, drops, the rename box.
Item {
    id: root
    property int renameRow: -1
    property var cutSet: ({})   // url -> true for the items cut to the clipboard (drawn dimmed)
    property real wheelFactor: 2.8
    property Item renameItem // the rename box while one is open (the mouse layer lets clicks reach it)
    property Item focusTarget
    property alias currentRow: list.currentRow
    readonly property alias flick: list
    readonly property int hoverRow: layer.hoverRow
    readonly property bool dragging: layer.dragging
    readonly property int rowH: list.rowHeight
    readonly property int headH: 30

    signal activated(int row)
    signal contextRequested(int row, real x, real y)
    signal middleClicked(int row)
    signal renameCommitted(int row, string text)
    signal renameCanceled
    signal zoom(int direction)

    // [key, title, width, sortKey]: the name column takes what the others leave
    // widths the user dragged, by column key (JSON, kept by the window's settings)
    property string savedWidths: ""
    signal widthsEdited(string json)
    property var over: ({})
    onSavedWidthsChanged: { try { over = savedWidths ? JSON.parse(savedWidths) : {} } catch (e) { over = {} } }
    function widthOf(c) { const w = over[c[0]]; return w > 0 ? w : c[2] }
    readonly property var cols: baseCols.map(c => [c[0], c[1], widthOf(c), c[3]])
    readonly property var baseCols: Dir.deepSearch
        ? [["origin", qsTr("Folder"), 200, -1], ["modified", qsTr("Date modified"), 160, 1], ["size", qsTr("Size"), 90, 2]]
        : Dir.isTrash
        ? [["origin", qsTr("Original location"), 230, -1], ["deleted", qsTr("Date deleted"), 160, -1], ["size", qsTr("Size"), 90, 2]]
        : (Dir.wantLengths
            ? [["modified", qsTr("Date modified"), 160, 1], ["type", qsTr("Type"), 140, 3], ["length", qsTr("Length"), 80, 4], ["size", qsTr("Size"), 90, 2]]
            : [["modified", qsTr("Date modified"), 160, 1], ["type", qsTr("Type"), 150, 3], ["size", qsTr("Size"), 90, 2]])
    readonly property real fixedW: cols.reduce((a, c) => a + c[2], 0) + 24
    readonly property real nameW: Math.max(160, list.width - fixedW)

    function scrollTo(row) { list.showRow(row) }
    // the middle of a row in window coordinates (where the Menu key opens its menu)
    function rowCenter(row) { return list.mapToItem(null, 12 + nameW / 2, list.rowRect(row).y + rowH / 2 - list.contentY) }
    function pageRows() { return Math.max(1, Math.floor(list.height / rowH)) }
    function target(row, key) {
        const n = Dir.count
        if (n === 0) return -1
        if (row < 0 && key !== Qt.Key_End) return 0
        switch (key) {
        case Qt.Key_Up: case Qt.Key_Left: return Math.max(0, row - 1)
        case Qt.Key_Down: case Qt.Key_Right: return Math.min(n - 1, row + 1)
        case Qt.Key_Home: return 0
        case Qt.Key_End: return n - 1
        case Qt.Key_PageUp: return Math.max(0, row - pageRows())
        case Qt.Key_PageDown: return Math.min(n - 1, row + pageRows())
        }
        return -1
    }

    // A drop goes into the folder row it is over (which lights up), anywhere else into the folder being shown.
    // A selected folder doesn't take one: it is among what is being dragged.
    DropArea {
        anchors.fill: list
        keys: ["text/uri-list"]
        function folderAt(x, y) {
            const row = list.rowAt(x, y + list.contentY)
            return row >= 0 && Dir.isDirAt(row) && !Dir.isSelected(row) ? row : -1
        }
        onPositionChanged: d => list.dropRow = folderAt(d.x, d.y)
        onExited: list.dropRow = -1
        // holding a dragged file still over a folder opens it, so it can be dropped deeper in
        property int springRow: list.dropRow
        onSpringRowChanged: if (springRow >= 0) spring.restart(); else spring.stop()
        Timer {
            id: spring
            interval: 900
            onTriggered: {
                const row = list.dropRow
                if (row >= 0 && Dir.isDirAt(row)) {
                    const to = Dir.urlAt(row)
                    list.dropRow = -1
                    Dir.open(to)
                }
            }
        }
        onDropped: d => {
            const row = folderAt(d.x, d.y)
            list.dropRow = -1
            if (d.hasUrls) {
                Ops.drop(d.urls, row >= 0 ? Dir.urlAt(row) : Dir.url, Theme.dropModifiers(d))
                d.accept(Qt.CopyAction)
            }
        }
    }

    // column titles; clicking one sorts by it
    Item {
        id: header
        width: parent.width
        height: root.headH
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
        Row {
            anchors.fill: parent
            anchors.leftMargin: 12
            Item {
                width: root.nameW
                height: parent.height
                Rectangle { anchors.fill: parent; color: nameArea.containsMouse ? Theme.hover : "transparent" }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 36
                    text: qsTr("Name")
                    color: Theme.textDim
                    font.family: Theme.font; font.pixelSize: 12
                }
                Icon { visible: Dir.sortKey === 0; name: Dir.sortDescending ? "go-down" : "go-up"; px: 12; x: parent.width - 20; anchors.verticalCenter: parent.verticalCenter; opacity: 0.7 }
                MouseArea { id: nameArea; anchors.fill: parent; hoverEnabled: true; onClicked: root.sortBy(0) }
            }
            Repeater {
                model: root.baseCols // not cols: a drag on an edge must not rebuild the titles under the mouse
                delegate: Item {
                    id: hc
                    required property var modelData
                    width: root.widthOf(modelData)
                    height: header.height
                    Rectangle { anchors.fill: parent; color: ha.containsMouse && hc.modelData[3] >= 0 ? Theme.hover : "transparent" }
                    Rectangle { width: 1; height: parent.height - 12; anchors.verticalCenter: parent.verticalCenter; color: Theme.line }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 10
                        width: parent.width - 28
                        elide: Text.ElideRight
                        text: hc.modelData[1]
                        color: Theme.textDim
                        font.family: Theme.font; font.pixelSize: 12
                    }
                    Icon { visible: hc.modelData[3] >= 0 && Dir.sortKey === hc.modelData[3]; name: Dir.sortDescending ? "go-down" : "go-up"; px: 12; x: parent.width - 20; anchors.verticalCenter: parent.verticalCenter; opacity: 0.7 }
                    MouseArea { id: ha; anchors.fill: parent; hoverEnabled: true; enabled: hc.modelData[3] >= 0; onClicked: root.sortBy(hc.modelData[3]) }
                    // The left edge can be dragged: the columns end at the right side, so this column grows to the
                    // left and the name column gives up the room. Double click puts the width back.
                    MouseArea {
                        x: -4; width: 9; height: parent.height
                        cursorShape: Qt.SplitHCursor
                        preventStealing: true
                        property real startX: 0
                        property real startW: 0
                        property real room: 0
                        function set(w) {
                            const o = Object.assign({}, root.over)
                            if (w > 0) o[hc.modelData[0]] = Math.round(w); else delete o[hc.modelData[0]]
                            root.over = o
                        }
                        onPressed: m => { startX = mapToItem(header, m.x, 0).x; startW = hc.width; room = Math.max(0, root.nameW - 160) }
                        onPositionChanged: m => {
                            if (pressed)
                                set(Math.max(60, Math.min(startW + room, startW - (mapToItem(header, m.x, 0).x - startX))))
                        }
                        onReleased: root.widthsEdited(JSON.stringify(root.over))
                        onDoubleClicked: { set(0); root.widthsEdited(JSON.stringify(root.over)) }
                    }
                }
            }
        }
    }
    function sortBy(key) {
        if (Dir.sortKey === key)
            Dir.sortDescending = !Dir.sortDescending
        else {
            Dir.sortKey = key
            Dir.sortDescending = false
        }
    }

    PaintedList {
        id: list
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 4
        model: Dir
        columns: root.cols
        nameWidth: root.nameW
        hoverRow: layer.dragging ? -1 : layer.hoverRow
        renameRow: root.renameRow
        focused: root.focusTarget ? root.focusTarget.activeFocus : false
        cutUrls: Object.keys(root.cutSet)
    }

    // the rename box sits where the name of its row is drawn
    Item {
        anchors.fill: list
        clip: true
        Loader {
            id: renamer
            active: root.renameRow >= 0
            onItemChanged: root.renameItem = item
            x: 12 + 38
            // the row's place comes from the view: date headers sit between the rows
            y: { list.contentHeight; return (active ? list.rowRect(root.renameRow).y : 0) - list.contentY + (root.rowH - 24) / 2 }
            width: Math.min(root.nameW - 46, 420)
            sourceComponent: RenameBox {
                readonly property int row: root.renameRow
                initial: list.nameAt(row)
                isDir: Dir.isDirAt(row)
                height: 24
                onCommitted: t => root.renameCommitted(row, t)
                onCanceled: root.renameCanceled()
            }
        }
    }

    MouseLayer {
        id: layer
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        view: list
        focusTarget: root.focusTarget
        passItem: root.renameItem
        hit: (x, y) => list.rowAt(x, y)
        hitContent: (x, y) => list.onContent(x, y)
        rowsInRect: rc => list.rowsInRect(rc)
        onActivated: row => root.activated(row)
        onContextRequested: (row, x, y) => root.contextRequested(row, x, y)
        onMiddleClicked: row => root.middleClicked(row)
    }

    WheelScroll { anchors.fill: parent; target: list; factor: root.wheelFactor }

    // above the mouse layer, so the bar can be grabbed
    Scroller { target: list; topInset: root.headH }
}
