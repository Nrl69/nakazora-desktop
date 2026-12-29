import QtQuick
import QtQuick.Layouts

// View only: services are not started or stopped from here.
Item {
    id: page
    property bool active: false
    property string filter: ""
    property string sortColumn: "name"
    property bool sortDesc: false
    property string selectedKey: ""
    property string pendingUnit: ""
    onActiveChanged: if (active) services.refresh()

    function select(unit) {
        selectedKey = unit
        pendingUnit = unit
    }
    Connections {
        target: services
        function onChanged() {
            if (!page.pendingUnit.length)
                return
            for (let i = 0; i < page.rows.length; ++i)
                if (page.rows[i].unit === page.pendingUnit) {
                    table.positionAt(i)
                    break
                }
            page.pendingUnit = ""
        }
    }

    readonly property var rows: {
        const f = filter.toLowerCase()
        const list = services.items.filter(r => !f.length || String(r.name).toLowerCase().indexOf(f) >= 0
                                           || String(r.description).toLowerCase().indexOf(f) >= 0 || String(r.pid) === f)
        const c = sortColumn, d = sortDesc
        list.sort((a, b) => {
            const r = c === "pid" ? (a.pid - b.pid) : String(a[c] || "").localeCompare(String(b[c] || ""))
            return d ? -r : r
        })
        return list
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            Layout.fillWidth: true
            title: "Services"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
            CmdButton { iconName: "arrow_clockwise_regular"; label: "Refresh"; onClicked: services.refresh() }
        }
        DataTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            jsRows: true
            keyRole: "unit"
            model: page.rows
            selectedKey: page.selectedKey
            sortColumn: page.sortColumn
            sortDesc: page.sortDesc
            columns: [
                { id: "name", title: "Name", width: 260, role: "name" },
                { id: "pid", title: "PID", width: 80, role: "pidText", align: "right" },
                { id: "description", title: "Description", width: 380, role: "description", dim: true },
                { id: "status", title: "Status", width: 100, role: "status" },
                { id: "group", title: "Group", width: 90, role: "group" }
            ]
            onSortRequested: (c) => { if (c === page.sortColumn) page.sortDesc = !page.sortDesc; else { page.sortColumn = c; page.sortDesc = false } }
            onRowClicked: (i, r) => page.selectedKey = r.unit
            onRowContextMenu: (i, r, x, y) => menu.openAt(table, x, y, [
                { text: "Go to details", enabled: r.pid > 0, action: () => win.goToDetails(r.pid) },
                { text: "Search online", action: () => actions.searchOnline(r.name) },
                { text: "Copy name", action: () => actions.copyText(r.unit) }
            ])
        }
    }
    PopupMenu { id: menu }
    Timer { interval: 5000; repeat: true; running: page.active; onTriggered: services.refresh() }
}
