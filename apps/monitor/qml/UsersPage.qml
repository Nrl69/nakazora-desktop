import QtQuick
import QtQuick.Layouts

Item {
    id: page
    property bool active: false
    readonly property var sel: usersModel.selected
    readonly property var columns: {
        const list = [
            { id: "name", title: "User", width: 300, role: "name" },
            { id: "status", title: "Status", width: 110, role: "status" },
            { id: "cpu", title: "CPU", width: 84, role: "cpuText", heat: "cpuHeat", align: "right", headerKey: "cpu" },
            { id: "mem", title: "Memory", width: 104, role: "memText", heat: "memHeat", align: "right", headerKey: "mem" },
            { id: "disk", title: "Disk", width: 96, role: "diskText", heat: "diskHeat", align: "right", headerKey: "disk" },
            { id: "net", title: "Network (TCP)", width: 112, role: "netText", heat: "netHeat", align: "right", headerKey: "net" }
        ]
        if (controller.gpuAvailable)
            list.push({ id: "gpu", title: "GPU", width: 76, role: "gpuText", heat: "gpuHeat", align: "right", headerKey: "gpu" })
        return list
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            Layout.fillWidth: true
            title: "Users"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
            CmdButton {
                iconName: "prohibited_regular"; label: "End task"
                enabledState: page.sel.kind === 2
                onClicked: {
                    const s = page.sel
                    const e = actions.endProcesses(usersModel.targetsOf(s.key, false))
                    if (e.length) win.showError(e)
                }
            }
        }
        DataTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: usersModel
            columns: page.columns
            headerValues: perf.header
            twoLineHeader: true
            sortColumn: usersModel.sortColumn
            sortDesc: usersModel.sortDescending
            selectedKey: usersModel.selectedKey
            onSortRequested: (c) => usersModel.sortBy(c)
            onToggleExpanded: (k) => usersModel.toggleExpanded(k)
            onRowClicked: (i, r) => usersModel.selectedKey = r.key
            onRowContextMenu: (i, r, x, y) => {
                if (r.kind === 3) {
                    menu.openAt(table, x, y, [{ text: r.expanded ? "Collapse" : "Expand", action: () => usersModel.toggleExpanded(r.key) }])
                    return
                }
                menu.openAt(table, x, y, [
                    { text: "End task", action: () => { const e = actions.endProcesses(usersModel.targetsOf(r.key, false)); if (e.length) win.showError(e) } },
                    { text: "Go to details", action: () => win.goToDetails(r.pid) },
                    { text: "Properties", action: () => dialogs.properties(r) }
                ])
            }
        }
    }
    PopupMenu { id: menu }
}
