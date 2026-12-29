pragma ComponentBehavior: Bound
import QtQuick
import StarViews

// Photos view: pictures and videos in rows at their real shapes, a line per month while sorted by date, folders and
// other files as small tiles after them. Painted by PaintedPhotos (C++); this file adds what sits on top: the mouse,
// drops, the rename box, the scroll bar. Its outside matches FileGrid, so Browser treats both alike.
Item {
    id: root
    property int iconSize: 96
    property var cutSet: ({})   // url -> true for the items cut to the clipboard (drawn dimmed)
    property int renameRow: -1
    property real wheelFactor: 2.8
    property Item renameItem // the rename box while one is open (the mouse layer lets clicks reach it)
    property Item focusTarget
    property alias currentRow: grid.currentRow
    readonly property alias flick: grid
    readonly property int hoverRow: layer.hoverRow
    readonly property bool dragging: layer.dragging

    signal activated(int row)
    signal contextRequested(int row, real x, real y)
    signal middleClicked(int row)
    signal renameCommitted(int row, string text)
    signal renameCanceled
    signal zoom(int direction)

    readonly property int cols: 1

    // the month lines here don't fold: a day folded in the other views would have its pictures missing with no way
    // back, so they are opened
    property bool opening: false
    function openFolded() {
        if (opening) return
        opening = true
        const g = Dir.groupList()
        for (let i = g.length - 1; i >= 0; --i)
            if (g[i].folded) Dir.toggleGroup(i)
        opening = false
    }
    Component.onCompleted: Qt.callLater(openFolded) // once the view it replaces is gone
    Connections {
        target: Dir
        function onGroupsChanged() { root.openFolded() }
    }

    function scrollTo(row) { grid.showRow(row) }
    function rangeRows(a, b) { return grid.rowsFromTo(a, b) }
    function pageRows() { return Math.max(1, Math.floor(grid.height / grid.rowHeight)) }
    // the middle of a row in window coordinates (where the Menu key opens its menu)
    function rowCenter(row) {
        const r = grid.rowRect(row)
        return grid.mapToItem(null, r.x + r.width / 2, r.y - grid.contentY + r.height / 2)
    }
    // the row a key press moves to (-1: not a movement key)
    function target(row, key) {
        const n = Dir.count
        if (n === 0) return -1
        if (row < 0 && key !== Qt.Key_End) return grid.rowNext(-1, 1)
        switch (key) {
        // the view shows the rows in its own order (pictures before the rest): it knows what is next to what
        case Qt.Key_Left: return grid.rowNext(row, -1)
        case Qt.Key_Right: return grid.rowNext(row, 1)
        case Qt.Key_Up: return grid.rowBeside(row, -1, false)
        case Qt.Key_Down: return grid.rowBeside(row, 1, false)
        case Qt.Key_Home: return grid.rowNext(-1, 1)
        case Qt.Key_End: return grid.rowNext(-1, -1)
        case Qt.Key_PageUp: return grid.rowBeside(row, -pageRows(), true)
        case Qt.Key_PageDown: return grid.rowBeside(row, pageRows(), true)
        }
        return -1
    }

    // A drop goes into the folder tile it is over (which lights up), anywhere else into the folder being shown.
    // A selected folder doesn't take one: it is among what is being dragged.
    DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        function folderAt(x, y) {
            const row = grid.rowAt(x, y + grid.contentY)
            return row >= 0 && Dir.isDirAt(row) && !Dir.isSelected(row) ? row : -1
        }
        onPositionChanged: d => grid.dropRow = folderAt(d.x, d.y)
        onExited: grid.dropRow = -1
        // holding a dragged file still over a folder opens it, so it can be dropped deeper in
        property int springRow: grid.dropRow
        onSpringRowChanged: if (springRow >= 0) spring.restart(); else spring.stop()
        Timer {
            id: spring
            interval: 900
            onTriggered: {
                const row = grid.dropRow
                if (row >= 0 && Dir.isDirAt(row)) {
                    const to = Dir.urlAt(row)
                    grid.dropRow = -1
                    Dir.open(to)
                }
            }
        }
        onDropped: d => {
            const row = folderAt(d.x, d.y)
            grid.dropRow = -1
            if (d.hasUrls) {
                Ops.drop(d.urls, row >= 0 ? Dir.urlAt(row) : Dir.url, Theme.dropModifiers(d))
                d.accept(Qt.CopyAction)
            }
        }
    }

    PaintedPhotos {
        id: grid
        anchors.fill: parent
        anchors.rightMargin: 4
        model: Dir
        iconSize: root.iconSize
        hoverRow: layer.dragging ? -1 : layer.hoverRow
        renameRow: root.renameRow
        focused: root.focusTarget ? root.focusTarget.activeFocus : false
        cutUrls: Object.keys(root.cutSet)
    }

    // the rename box sits along the bottom of its picture or tile
    Item {
        anchors.fill: grid
        clip: true
        Loader {
            id: renamer
            active: root.renameRow >= 0
            readonly property rect tile: { grid.contentY; grid.contentHeight; grid.width; grid.iconSize; return active ? grid.rowRect(root.renameRow) : Qt.rect(0, 0, 0, 0) }
            onItemChanged: root.renameItem = item
            x: Math.min(tile.x + 4, grid.width - width)
            y: tile.y - grid.contentY + tile.height - 40
            width: Math.max(tile.width - 8, 180)
            sourceComponent: RenameBox {
                readonly property int row: root.renameRow
                initial: grid.nameAt(row)
                isDir: Dir.isDirAt(row)
                multiline: true
                height: 36
                onCommitted: t => root.renameCommitted(row, t)
                onCanceled: root.renameCanceled()
            }
        }
    }

    MouseLayer {
        id: layer
        anchors.fill: parent
        view: grid
        focusTarget: root.focusTarget
        passItem: root.renameItem
        hit: (x, y) => grid.rowAt(x, y)
        rowsInRect: rc => grid.rowsInRect(rc)
        rangeRows: (a, b) => grid.rowsFromTo(a, b)
        onActivated: row => root.activated(row)
        onContextRequested: (row, x, y) => root.contextRequested(row, x, y)
        onMiddleClicked: row => root.middleClicked(row)
    }

    WheelScroll { anchors.fill: parent; target: grid; factor: root.wheelFactor }

    // above the mouse layer, so the bar can be grabbed
    Scroller { target: grid }

    WheelHandler {
        acceptedModifiers: Qt.ControlModifier
        onWheel: e => root.zoom(e.angleDelta.y > 0 ? 1 : -1)
    }
}
