import QtQuick
import QtQuick.Layouts

Item {
    id: page
    property bool active: false
    property string filter: ""
    property string sortColumn: "name"
    property bool sortDesc: false
    property string selectedKey: ""
    readonly property var selectedRow: {
        for (const r of startupApps.items)
            if (r.id === selectedKey) return r
        return ({})
    }
    onActiveChanged: if (active) startupApps.refresh()

    readonly property var allColumns: [
        { id: "publisher", title: "Publisher", width: 170, role: "publisher" },
        { id: "status", title: "Status", width: 110, role: "status" },
        { id: "impact", title: "Startup impact", width: 130, role: "impact" },
        { id: "type", title: "Startup type", width: 180, role: "type", dim: true },
        { id: "startupTime", title: "Startup time", width: 110, role: "startupTime", align: "right" },
        { id: "command", title: "Command line", width: 360, role: "command", dim: true }
    ]
    property var shown: win.appSettings.startupColumns.split(",")
    readonly property var columns: {
        const list = [{ id: "name", title: "Name", width: 300, role: "name" }]
        for (const c of allColumns)
            if (shown.indexOf(c.id) >= 0) list.push(c)
        return list
    }
    readonly property var rows: {
        const f = filter.toLowerCase()
        const list = startupApps.items.filter(r => !f.length || String(r.name).toLowerCase().indexOf(f) >= 0 || String(r.command).toLowerCase().indexOf(f) >= 0)
        const c = sortColumn, d = sortDesc
        list.sort((a, b) => { const r = String(a[c] || "").localeCompare(String(b[c] || "")); return d ? -r : r })
        return list
    }
    function toggle(row) {
        if (!row.id)
            return
        if (!row.editable) {
            win.showError(row.reason || "This entry can't be changed here.")
            return
        }
        const e = startupApps.setEnabled(row.id, row.status !== "Enabled")
        if (e.length)
            win.showError(e)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            Layout.fillWidth: true
            title: "Startup apps"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
            CmdButton {
                iconName: page.selectedRow.status === "Enabled" ? "prohibited_regular" : "checkmark_regular"
                label: page.selectedRow.status === "Enabled" ? "Disable" : "Enable"
                enabledState: !!page.selectedRow.id && !!page.selectedRow.editable
                onClicked: page.toggle(page.selectedRow)
            }
            CmdButton {
                id: more
                iconName: "more_horizontal_regular"; label: ""
                onClicked: menu.openAt(more, 0, more.height, [
                    { text: "Open file location", enabled: !!page.selectedRow.path, action: () => actions.openFileLocation(page.selectedRow.path) },
                    { text: "Search online", enabled: !!page.selectedRow.name, action: () => actions.searchOnline(page.selectedRow.name) },
                    { text: "Refresh", action: () => startupApps.refresh() }
                ])
            }
        }
        Item {
            Layout.fillWidth: true
            implicitHeight: startupApps.biosTime.length ? 30 : 0
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                visible: startupApps.biosTime.length > 0
                text: "Last BIOS time:  " + startupApps.biosTime
                color: Theme.text2
                font.family: Theme.font
                font.pixelSize: Theme.smallSize
            }
        }
        DataTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            jsRows: true
            keyRole: "id"
            model: page.rows
            columns: page.columns
            selectedKey: page.selectedKey
            sortColumn: page.sortColumn
            sortDesc: page.sortDesc
            onSortRequested: (c) => { if (c === page.sortColumn) page.sortDesc = !page.sortDesc; else { page.sortColumn = c; page.sortDesc = false } }
            onRowClicked: (i, r) => page.selectedKey = r.id
            onHeaderContextMenu: (x, y) => {
                const items = []
                for (const c of page.allColumns)
                    items.push({ text: c.title, checked: page.shown.indexOf(c.id) >= 0, action: () => {
                        const s = page.shown.slice(); const i = s.indexOf(c.id)
                        if (i >= 0) s.splice(i, 1); else s.push(c.id)
                        win.appSettings.startupColumns = s.join(",")
                    } })
                menu.openAt(table, x, y, items)
            }
            onRowContextMenu: (i, r, x, y) => menu.openAt(table, x, y, [
                { text: r.status === "Enabled" ? "Disable" : "Enable", enabled: !!r.editable, action: () => page.toggle(r) },
                { separator: true },
                { text: "Open file location", enabled: !!r.path, action: () => actions.openFileLocation(r.path) },
                { text: "Search online", action: () => actions.searchOnline(r.name) },
                { text: "Copy command line", enabled: !!r.command, action: () => actions.copyText(r.command) }
            ])
            onRowDoubleClicked: (i, r) => { if (!r.editable && r.reason) win.showError(r.reason) }
        }
    }
    PopupMenu { id: menu }
}
