import QtQuick

// The mouse for a file view, like Windows: click selects, Ctrl/Shift extend, drag on empty space draws a selection
// rectangle, dragging selected items starts a drag and drop, double click opens, right click asks for a menu.
// The view supplies two functions: hit(x, y) -> row (content coordinates) and rowsInRect(rect) -> rows.
MouseArea {
    id: ml
    required property var view
    property var hit: function (x, y) { return -1 }
    property var rowsInRect: function (r) { return [] }
    // true when (x, y) is on what can be dragged away (an icon, a file name). Elsewhere on a row, dragging draws the
    // selection rectangle instead, like Explorer: otherwise a full-width row would leave no empty space to start from.
    property var hitContent: function (x, y) { return true }
    // the rows from one to another as the view shows them, when that is not the model's order (null: the model's)
    property var rangeRows: null
    function selectStretch(from, to, additive) {
        if (rangeRows) Dir.setSelection(rangeRows(from, to), additive)
        else Dir.selectRange(from, to, additive)
    }
    property bool bandOnDrag: false
    property Item focusTarget
    property int hoverRow: -1
    property int anchorRow: -1
    property bool rubbing: false
    property bool dragging: false
    property bool dragUsed: false
    property int pressBtn: Qt.NoButton
    // The rename box (set by the view while a name is being edited): presses on it go to it, not to this layer,
    // so clicking inside the box to move the cursor doesn't end the rename.
    property Item passItem

    // A point of the visible area in the view's content coordinates. The origin moves when rows are added or removed
    // above the visible part, so it has to be part of every conversion (and back).
    function toContentX(mx) { return mx + view.contentX - view.originX }
    function toContentY(my) { return my + view.contentY - view.originY }
    function updateHover() {
        hoverRow = containsMouse && !pressed ? hit(toContentX(lastX), toContentY(lastY)) : hoverRow
        view.hoverHeader = containsMouse && !pressed ? view.headerAt(toContentX(lastX), toContentY(lastY)) : -1
    }
    // the wheel moves the content under a still mouse: the highlight must follow
    Connections {
        target: ml.view
        function onContentYChanged() { if (ml.containsMouse && !ml.pressed) ml.updateHover() }
        function onContentHeightChanged() { if (ml.containsMouse && !ml.pressed) ml.updateHover() }
    }

    signal activated(int row)
    signal contextRequested(int row, real x, real y)
    signal middleClicked(int row)

    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    hoverEnabled: true

    property int pressRow: -1
    property bool deferSingle: false
    property point pressPos
    property point rubberStart
    property var baseRows: []
    property bool moved: false

    onPressed: m => {
        if (passItem && passItem.visible) {
            const q = mapToItem(passItem, m.x, m.y)
            if (q.x >= 0 && q.y >= 0 && q.x <= passItem.width && q.y <= passItem.height) {
                m.accepted = false // the rename box handles it
                return
            }
        }
        if (focusTarget)
            focusTarget.forceActiveFocus()
        pressBtn = m.button
        // a drag that never reported its end (or whose image never came) must not block the next one
        if (dragging && !dragProxy.Drag.active)
            dragging = false
        dragUsed = false
        const cx = toContentX(m.x)
        const cy = toContentY(m.y)
        // a click on a date header folds its group away or opens it, and does nothing else (no selection rectangle)
        const header = m.button === Qt.LeftButton ? view.headerAt(cx, cy) : -1
        if (header >= 0) {
            pressRow = -1
            pressBtn = Qt.NoButton
            deferSingle = false
            moved = false
            anchorRow = -1 // the rows below the header get other numbers
            view.currentRow = -1
            view.toggleHeader(header)
            return
        }
        pressRow = hit(cx, cy)
        moved = false
        if (m.button === Qt.MiddleButton) {
            if (pressRow >= 0)
                middleClicked(pressRow)
            return
        }
        if (m.button === Qt.RightButton) {
            if (pressRow >= 0 && !Dir.isSelected(pressRow))
                Dir.selectOnly(pressRow)
            else if (pressRow < 0)
                Dir.clearSelection()
            const p = mapToItem(null, m.x, m.y)
            contextRequested(pressRow, p.x, p.y)
            return
        }
        pressPos = Qt.point(m.x, m.y)
        deferSingle = false
        bandOnDrag = pressRow >= 0 && !hitContent(cx, cy)
        if (pressRow >= 0) {
            if ((m.modifiers & Qt.ControlModifier) && (m.modifiers & Qt.ShiftModifier)) {
                // Ctrl+Shift: the whole stretch from the last Ctrl-clicked item is added to what is already selected
                selectStretch(anchorRow < 0 ? pressRow : anchorRow, pressRow, true)
                if (anchorRow < 0)
                    anchorRow = pressRow
            } else if (m.modifiers & Qt.ControlModifier) {
                Dir.toggle(pressRow)
                anchorRow = pressRow
            } else if (m.modifiers & Qt.ShiftModifier) {
                selectStretch(anchorRow < 0 ? pressRow : anchorRow, pressRow, false)
            } else if (!Dir.isSelected(pressRow)) {
                Dir.selectOnly(pressRow)
                anchorRow = pressRow
            } else {
                deferSingle = true // might be the start of dragging the whole selection
            }
            view.currentRow = pressRow
        } else {
            const additive = (m.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) !== 0
            baseRows = additive ? Dir.selectedRows() : []
            if (!additive)
                Dir.clearSelection()
            rubberStart = Qt.point(cx, cy)
            rubbing = true
            updateRubber(m.x, m.y)
        }
    }

    function updateRubber(mx, my) {
        const cx = Math.max(0, toContentX(mx))
        const cy = toContentY(my)
        const x = Math.min(rubberStart.x, cx)
        const y = Math.min(rubberStart.y, cy)
        const w = Math.abs(cx - rubberStart.x)
        const h = Math.abs(cy - rubberStart.y)
        band.x = x - (view.contentX - view.originX)
        band.y = y - (view.contentY - view.originY)
        band.width = w
        band.height = h
        const rows = rowsInRect(Qt.rect(x, y, w, h))
        Dir.setSelection(rows.concat(baseRows), false)
    }

    property real lastX: 0
    property real lastY: 0
    onPositionChanged: m => {
        lastX = m.x
        lastY = m.y
        if (!pressed) {
            hoverRow = hit(toContentX(m.x), toContentY(m.y))
            view.hoverHeader = view.headerAt(toContentX(m.x), toContentY(m.y))
            return
        }
        // only the left button drags or draws a selection rectangle: moving with the right or middle button held
        // (a context menu is opening) must not pick items up
        if (pressBtn !== Qt.LeftButton)
            return
        if (rubbing) {
            moved = true
            updateRubber(m.x, m.y)
            scrollTimer.running = (m.y < 28 || m.y > height - 28)
            return
        }
        if (pressRow >= 0 && !dragging) {
            const dx = m.x - pressPos.x, dy = m.y - pressPos.y
            if (dx * dx + dy * dy > 64) {
                moved = true
                if (bandOnDrag) {
                    // started on the blank part of a row: this is a selection rectangle, not a drag of the item
                    const additive = (m.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) !== 0
                    baseRows = additive ? Dir.selectedRows().filter(r => r !== pressRow) : []
                    rubberStart = Qt.point(toContentX(pressPos.x), toContentY(pressPos.y))
                    pressRow = -1
                    deferSingle = false
                    rubbing = true
                    updateRubber(m.x, m.y)
                } else {
                    startDrag()
                }
            }
        }
    }

    Timer {
        id: scrollTimer
        interval: 30
        repeat: true
        onTriggered: {
            const step = ml.lastY < 28 ? -18 : 18
            const minY = ml.view.originY
            const maxY = Math.max(minY, minY + ml.view.contentHeight - ml.view.height)
            ml.view.contentY = Math.max(minY, Math.min(maxY, ml.view.contentY + step))
            ml.updateRubber(ml.lastX, ml.lastY)
        }
    }

    onReleased: m => {
        pressBtn = Qt.NoButton
        scrollTimer.running = false
        if (rubbing) {
            rubbing = false
            band.width = 0
            band.height = 0
        }
        if (!moved && deferSingle && pressRow >= 0)
            Dir.selectOnly(pressRow)
        deferSingle = false
    }
    onCanceled: {
        pressBtn = Qt.NoButton
        scrollTimer.running = false
        rubbing = false
        band.width = 0
        band.height = 0
    }
    onExited: { hoverRow = -1; view.hoverHeader = -1 }
    onDoubleClicked: m => {
        if (m.button !== Qt.LeftButton || pressRow < 0 || (m.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) return
        // the button is still down while the folder opens: letting it go, or moving it, must not do anything to the item
        // with this number in there
        const row = pressRow
        pressRow = -1
        deferSingle = false
        activated(row)
    }

    // ----- dragging the selection out (to a folder tile, the sidebar, or another app)
    function startDrag() {
        if (dragging || dragUsed)
            return
        dragUsed = true // one drag per press: a cancelled drag (Esc) mustn't restart while the button is still down
        const urls = Dir.selectedUrls()
        if (urls.length === 0)
            return
        dragging = true
        dragWatchdog.restart()
        badgeText.text = urls.length === 1 ? view.nameAt(pressRow) : urls.length + " items"
        dragProxy.uriList = Ops.realUrls(urls).map(u => u.toString()).join("\r\n")
        badge.grabToImage(function (res) {
            dragProxy.Drag.imageSource = res.url
            dragProxy.Drag.active = true
        })
    }

    // if the drag never gets going (the image grab fails), don't stay in the "dragging" state for ever
    Timer {
        id: dragWatchdog
        interval: 1500
        onTriggered: if (!dragProxy.Drag.active) ml.dragging = false
    }

    Item {
        id: dragProxy
        property string uriList
        width: 1; height: 1
        Drag.dragType: Drag.Automatic
        // another program may only copy what is in the bin (moved away by one, the note of where it came from would stay)
        Drag.supportedActions: Dir.isTrash ? Qt.CopyAction : Qt.CopyAction | Qt.MoveAction | Qt.LinkAction
        Drag.proposedAction: Dir.isTrash ? Qt.CopyAction : Qt.MoveAction
        Drag.mimeData: { "text/uri-list": uriList }
        Drag.hotSpot: Qt.point(20, 14)
        Drag.onDragFinished: {
            dragProxy.Drag.active = false
            ml.dragging = false
            dragWatchdog.stop()
        }
    }

    Rectangle {
        id: badge
        x: -2000
        width: badgeRow.implicitWidth + 20
        height: 30
        radius: 8
        color: Theme.selection
        border.color: Theme.selectionLine
        Row {
            id: badgeRow
            anchors.centerIn: parent
            spacing: 6
            Icon { name: "document-multiple"; px: 16; anchors.verticalCenter: parent.verticalCenter }
            Text { id: badgeText; color: Theme.text; font.family: Theme.font; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
        }
    }

    // The whole name of the file under a resting mouse, when the view had to cut it short
    property int tipRow: -1
    onHoverRowChanged: { tipRow = -1; if (hoverRow >= 0) tipTimer.restart(); else tipTimer.stop() }
    onPressedChanged: { tipRow = -1; tipTimer.stop() }
    Timer {
        id: tipTimer
        interval: 650
        onTriggered: {
            if (ml.hoverRow >= 0 && ml.containsMouse && !ml.pressed && !ml.dragging && !(ml.passItem && ml.passItem.visible)
                    && ml.view.nameIsCut && ml.view.nameIsCut(ml.hoverRow))
                ml.tipRow = ml.hoverRow
        }
    }
    Rectangle {
        id: tip
        visible: ml.tipRow >= 0 && ml.tipRow === ml.hoverRow
        z: 20
        radius: 6
        color: Theme.menuBg
        border.color: Theme.line
        width: Math.min(tipText.implicitWidth, Math.min(460, ml.width - 24)) + 16
        height: tipText.height + 10
        x: Math.max(4, Math.min(ml.width - width - 4, ml.lastX + 12))
        y: ml.lastY + 22 + height > ml.height ? Math.max(4, ml.lastY - height - 8) : ml.lastY + 22
        onVisibleChanged: if (visible) tipText.text = ml.view.nameAt(ml.tipRow)
        Text {
            id: tipText
            x: 8; y: 5
            width: parent.width - 16
            wrapMode: Text.WrapAnywhere
            color: Theme.text
            font.family: Theme.font; font.pixelSize: 12
        }
    }

    // the selection rectangle
    Rectangle {
        id: band
        visible: ml.rubbing && width > 2 && height > 2
        color: Qt.rgba(1, 1, 1, 0.12)
        border.color: Qt.rgba(1, 1, 1, 0.7)
        border.width: 1
        z: 10
    }
}
