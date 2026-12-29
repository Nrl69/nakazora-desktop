import QtQuick
import QtQuick.Controls.Basic

// The table used by every list page. Columns: { id, title, width, align: "left"|"right", role, heat, header, sort }.
// With a C++ ProcessModel (jsRows false) rows are read from model roles; with a JS array (jsRows true) from modelData.
// The first column is the name column: it gets the indentation, expand arrow and icon, and stretches to fill.
Item {
    id: table
    property var model
    property bool jsRows: false
    property var columns: []
    property bool twoLineHeader: false
    property string sortColumn: ""
    property bool sortDesc: false
    property string selectedKey: ""
    property string keyRole: "key"
    property var widths: ({})
    // header figures (perf.header) kept apart from `columns`, so a new figure each second doesn't rebuild every cell
    property var headerValues: ({})
    readonly property alias view: list

    signal sortRequested(string column)
    signal rowClicked(int index, var row)
    signal rowDoubleClicked(int index, var row)
    signal rowContextMenu(int index, var row, real x, real y)
    signal headerContextMenu(real x, real y)
    signal toggleExpanded(string key)
    signal deletePressed()

    function colWidth(c, i) {
        const w = widths[c.id] !== undefined ? widths[c.id] : (c.width || 100)
        if (i !== 0)
            return w
        let others = 0
        for (let k = 1; k < columns.length; ++k)
            others += widths[columns[k].id] !== undefined ? widths[columns[k].id] : (columns[k].width || 100)
        return Math.max(w, list.width - others)
    }
    readonly property real totalWidth: {
        let t = 0
        for (let i = 0; i < columns.length; ++i)
            t += colWidth(columns[i], i)
        return t
    }
    function rowAt(index) {
        return jsRows ? model[index] : null
    }
    function positionAt(index) { list.positionViewAtIndex(index, ListView.Contain) }

    ListView {
        id: list
        anchors.fill: parent
        clip: true
        model: table.model
        contentWidth: table.totalWidth
        flickableDirection: Flickable.AutoFlickIfNeeded
        boundsBehavior: Flickable.StopAtBounds
        headerPositioning: ListView.OverlayHeader
        reuseItems: true
        cacheBuffer: 200
        focus: true
        keyNavigationEnabled: false
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

        Keys.onPressed: (event) => {
            const n = list.count
            let cur = -1
            for (let i = 0; i < n && table.selectedKey.length; ++i) {
                const it = list.itemAtIndex(i)
                if (it && it.rowKey === table.selectedKey) { cur = i; break }
            }
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                const next = Math.max(0, Math.min(n - 1, (cur < 0 ? -1 : cur) + (event.key === Qt.Key_Down ? 1 : -1)))
                list.positionViewAtIndex(next, ListView.Contain)
                const it = list.itemAtIndex(next)
                if (it)
                    table.rowClicked(next, it.r)
                event.accepted = true
            } else if (event.key === Qt.Key_Delete) {
                table.deletePressed()
                event.accepted = true
            } else if ((event.key === Qt.Key_Right || event.key === Qt.Key_Left) && cur >= 0) {
                const it = list.itemAtIndex(cur)
                if (it && it.r.expandable && (event.key === Qt.Key_Right) !== !!it.r.expanded)
                    table.toggleExpanded(it.rowKey)
                event.accepted = true
            }
        }

        header: Rectangle {
            z: 2
            width: Math.max(list.width, table.totalWidth)
            height: table.twoLineHeader ? 58 : 36
            color: Theme.layer
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.divider }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onClicked: (m) => table.headerContextMenu(m.x, m.y)
            }
            Row {
                height: parent.height
                Repeater {
                    model: table.columns
                    delegate: Item {
                        id: hcell
                        required property var modelData
                        required property int index
                        readonly property bool alignRight: modelData.align === "right"
                        readonly property bool sorted: table.sortColumn === (modelData.sort || modelData.id)
                        width: table.colWidth(modelData, index)
                        height: parent.height
                        Rectangle { anchors.fill: parent; color: harea.containsMouse ? Theme.hover : "transparent" }
                        Image { // sort arrow at the top, as in Task Manager
                            visible: hcell.sorted
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 1
                            width: 10; height: 10
                            sourceSize: Qt.size(10, 10)
                            source: Theme.icon(table.sortDesc ? "chevron_down_regular" : "chevron_up_regular", Theme.text3)
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: hcell.alignRight ? undefined : parent.left
                            anchors.right: hcell.alignRight ? parent.right : undefined
                            anchors.leftMargin: hcell.index === 0 ? 16 : 10
                            anchors.rightMargin: 12
                            spacing: 0
                            Text {
                                readonly property string value: hcell.modelData.headerKey ? (table.headerValues[hcell.modelData.headerKey] || "") : ""
                                visible: table.twoLineHeader && value.length > 0
                                anchors.right: hcell.alignRight ? parent.right : undefined
                                text: value
                                color: (hcell.modelData.headerKey === "cpu" && table.headerValues.cpuValue >= 90)
                                       || (hcell.modelData.headerKey === "mem" && table.headerValues.memValue >= 90) ? Theme.danger : Theme.text
                                font.family: Theme.font
                                font.pixelSize: 18
                                font.weight: Font.DemiBold
                            }
                            Text {
                                anchors.right: hcell.alignRight ? parent.right : undefined
                                text: hcell.modelData.title
                                color: Theme.text2
                                font.family: Theme.font
                                font.pixelSize: table.twoLineHeader && hcell.modelData.headerKey ? Theme.smallSize : 13
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, hcell.width - 20)
                            }
                        }
                        MouseArea {
                            id: harea
                            anchors.fill: parent
                            anchors.rightMargin: 4
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: (m) => {
                                if (m.button === Qt.RightButton)
                                    table.headerContextMenu(hcell.x + m.x, m.y)
                                else
                                    table.sortRequested(hcell.modelData.sort || hcell.modelData.id)
                            }
                        }
                        Rectangle { // column divider and resize handle
                            anchors.right: parent.right
                            width: 1; height: parent.height - 16
                            anchors.verticalCenter: parent.verticalCenter
                            color: Theme.divider
                        }
                        MouseArea {
                            anchors.right: parent.right
                            anchors.rightMargin: -3
                            width: 7; height: parent.height
                            cursorShape: Qt.SplitHCursor
                            property real startX
                            property real startW
                            onPressed: (m) => { startX = mapToItem(table, m.x, 0).x; startW = hcell.width }
                            onPositionChanged: (m) => {
                                const w = Math.max(48, startW + mapToItem(table, m.x, 0).x - startX)
                                const copy = Object.assign({}, table.widths)
                                copy[hcell.modelData.id] = w
                                table.widths = copy
                            }
                        }
                    }
                }
            }
        }

        delegate: Item {
            id: rowItem
            required property int index
            required property var model
            readonly property var r: table.jsRows ? model.modelData : model
            readonly property string rowKey: r ? String(r[table.keyRole]) : ""
            readonly property bool isHeader: !table.jsRows && r.kind === 0
            readonly property bool isSel: rowKey.length > 0 && rowKey === table.selectedKey
            width: Math.max(list.width, table.totalWidth)
            height: isHeader ? 40 : Theme.rowHeight

            Row {
                height: parent.height
                Repeater {
                    model: table.columns
                    delegate: Item {
                        id: cell
                        required property var modelData
                        required property int index
                        readonly property var c: modelData
                        readonly property bool alignRight: c.align === "right"
                        width: table.colWidth(c, index)
                        height: rowItem.height
                        Rectangle {
                            anchors.fill: parent
                            anchors.topMargin: 0.5; anchors.bottomMargin: 0.5
                            visible: !!cell.c.heat && !rowItem.isHeader
                            color: Theme.heat(rowItem.r[cell.c.heat] || 0)
                        }
                        // name column
                        Item {
                            visible: cell.index === 0
                            anchors.fill: parent
                            readonly property int indent: (rowItem.r.depth || 0) * 26
                            Image {
                                id: chevron
                                visible: !!rowItem.r.expandable
                                x: 6 + parent.indent
                                anchors.verticalCenter: parent.verticalCenter
                                width: 12; height: 12
                                sourceSize: Qt.size(12, 12)
                                source: Theme.icon(rowItem.r.expanded ? "chevron_down_regular" : "chevron_right_regular", Theme.text2)
                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -8
                                    onClicked: table.toggleExpanded(rowItem.rowKey)
                                }
                            }
                            Image {
                                id: rowIcon
                                visible: !rowItem.isHeader
                                x: 26 + parent.indent
                                anchors.verticalCenter: parent.verticalCenter
                                width: 16; height: 16
                                sourceSize: Qt.size(16, 16)
                                asynchronous: false
                                source: {
                                    if (rowItem.isHeader)
                                        return ""
                                    const ic = rowItem.r.icon || ""
                                    if (ic === "@person") return Theme.icon("person_regular", Theme.text)
                                    if (ic === "@unit") return Theme.icon("puzzle_piece_regular", Theme.text)
                                    if (ic === "@window") return Theme.icon("window_new_regular", Theme.text2)
                                    return "image://icon/app/" + (ic.length ? ic : (rowItem.r.procName || rowItem.r.name || ""))
                                }
                            }
                            Text {
                                x: rowItem.isHeader ? 26 + parent.indent : rowIcon.x + 26
                                width: parent.width - x - 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: (rowItem.r.name || "") + ((rowItem.r.count > 1 || (rowItem.isHeader && rowItem.r.count > 0)) ? " (" + rowItem.r.count + ")" : "")
                                color: Theme.text
                                elide: Text.ElideRight
                                font.family: Theme.font
                                font.pixelSize: Theme.fontSize
                                font.weight: rowItem.isHeader ? Font.DemiBold : Font.Normal
                            }
                        }
                        // status column: the leaf for Efficiency mode, the pause sign for suspended (Task Manager's icons)
                        Row {
                            visible: cell.index !== 0 && cell.c.id === "status" && !rowItem.isHeader && !table.jsRows
                            anchors.verticalCenter: parent.verticalCenter
                            x: 10
                            spacing: 6
                            Image {
                                visible: !!rowItem.r.efficient || !!rowItem.r.suspended
                                anchors.verticalCenter: parent.verticalCenter
                                width: 16; height: 16
                                sourceSize: Qt.size(16, 16)
                                source: rowItem.r.suspended ? Theme.icon("pause_regular", Theme.text2) : Theme.icon("leaf_one_filled", Theme.leaf)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: table.columns.length > 0 && cell.c.statusText === true
                                text: rowItem.r.suspended ? "Suspended" : rowItem.r.efficient ? "Efficiency mode" : ""
                                color: Theme.text2
                                font.family: Theme.font
                                font.pixelSize: Theme.smallSize
                            }
                        }
                        Text {
                            visible: cell.index !== 0 && !(cell.c.id === "status" && !table.jsRows && cell.c.statusText === true)
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: cell.alignRight ? undefined : parent.left
                            anchors.right: cell.alignRight ? parent.right : undefined
                            anchors.leftMargin: 10
                            anchors.rightMargin: 12
                            width: Math.min(implicitWidth, cell.width - 22)
                            elide: Text.ElideRight
                            text: {
                                if (rowItem.isHeader || cell.index === 0 || !cell.c.role)
                                    return ""
                                const v = rowItem.r[cell.c.role]
                                if (cell.c.statusText === true && !table.jsRows)
                                    return ""
                                return v === undefined || v === null ? "" : String(v)
                            }
                            color: cell.c.dim ? Theme.text2 : Theme.text
                            font.family: Theme.font
                            font.pixelSize: Theme.fontSize
                        }
                    }
                }
            }
            Rectangle {
                anchors.fill: parent
                color: rowItem.isSel ? Theme.selected : area.containsMouse ? Theme.hover : "transparent"
                border.width: rowItem.isSel ? 1 : 0
                border.color: Theme.dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.1)
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                z: -1
                onPressed: list.forceActiveFocus()
                onClicked: (m) => {
                    if (rowItem.isHeader) {
                        table.toggleExpanded(rowItem.rowKey)
                        return
                    }
                    table.rowClicked(rowItem.index, rowItem.r)
                    if (m.button === Qt.RightButton) {
                        const p = mapToItem(table, m.x, m.y)
                        table.rowContextMenu(rowItem.index, rowItem.r, p.x, p.y)
                    }
                }
                onDoubleClicked: {
                    if (rowItem.r.expandable && !table.jsRows)
                        table.toggleExpanded(rowItem.rowKey)
                    table.rowDoubleClicked(rowItem.index, rowItem.r)
                }
            }
        }
    }
}
