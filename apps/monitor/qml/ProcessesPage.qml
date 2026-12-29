import QtQuick
import QtQuick.Layouts

Item {
    id: page
    property bool active: false
    readonly property var sel: processModel.selected

    // every column the header menu offers; `on` comes from the saved list
    readonly property var allColumns: [
        { id: "type", title: "Type", width: 150, role: "type", sort: "type", dim: true },
        { id: "status", title: "Status", width: 120, role: "status", statusText: true },
        { id: "pid", title: "PID", width: 80, role: "pid", align: "right" },
        { id: "procName", title: "Process name", width: 150, role: "procName" },
        { id: "cmdline", title: "Command line", width: 320, role: "cmdline", dim: true },
        { id: "cpu", title: "CPU", width: 84, role: "cpuText", heat: "cpuHeat", align: "right", headerKey: "cpu" },
        { id: "mem", title: "Memory", width: 104, role: "memText", heat: "memHeat", align: "right", headerKey: "mem" },
        { id: "pss", title: "Memory (fair share)", width: 130, role: "pssText", align: "right" },
        { id: "rss", title: "Memory (resident)", width: 130, role: "rssText", align: "right" },
        { id: "swap", title: "Swap", width: 96, role: "swapText", align: "right" },
        { id: "commit", title: "Commit size", width: 110, role: "commitText", align: "right" },
        { id: "disk", title: "Disk", width: 96, role: "diskText", heat: "diskHeat", align: "right", headerKey: "disk" },
        { id: "net", title: "Network (TCP)", width: 112, role: "netText", heat: "netHeat", align: "right", headerKey: "net" },
        { id: "gpu", title: "GPU", width: 76, role: "gpuText", heat: "gpuHeat", align: "right", headerKey: "gpu" },
        { id: "gpuMem", title: "GPU memory", width: 110, role: "gpuMemText", heat: "gpuMemHeat", align: "right", headerKey: "gpuMem" }
    ]
    property var shown: win.appSettings.processColumns.split(",")
    readonly property var columns: {
        const list = [{ id: "name", title: "Name", width: 300, role: "name" }]
        for (const c of allColumns) {
            if (shown.indexOf(c.id) < 0)
                continue
            if ((c.id === "gpu" || c.id === "gpuMem") && !controller.gpuAvailable)
                continue
            const copy = Object.assign({}, c)
            if (c.id === "mem")
                copy.title = win.appSettings.memoryKind === "pss" ? "Memory (fair share)" : win.appSettings.memoryKind === "rss" ? "Memory (resident)" : "Memory"
            list.push(copy)
        }
        return list
    }
    function toggleColumn(id) {
        const s = shown.slice()
        const i = s.indexOf(id)
        if (i >= 0) s.splice(i, 1); else s.push(id)
        win.appSettings.processColumns = s.join(",")
    }

    function endSelected() {
        const s = sel
        if (!s.key || s.kernel)
            return
        const targets = processModel.targetsOf(s.key, false)
        if (!targets.length)
            return
        const e = actions.endProcesses(targets)
        if (e.length)
            win.showError(e)
    }
    function efficiencySelected() {
        const s = sel
        if (!s.key || s.kernel)
            return
        const turnOn = !s.efficient
        const apply = () => {
            // an app or group: every process in it, as Task Manager does for a process tree
            const t = processModel.targetsOf(s.key, false)
            let err = ""
            for (let i = 0; i + 1 < t.length; i += 2) {
                const e = actions.setEfficiency(t[i], t[i + 1], turnOn)
                if (e.length && !err.length) err = e
            }
            if (err.length) win.showError(err)
            controller.refreshNow()
        }
        if (turnOn && win.appSettings.askEfficiency)
            dialogs.confirmEfficiency(s.name, apply)
        else
            apply()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            id: cmd
            Layout.fillWidth: true
            title: "Processes"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
            CmdButton {
                iconName: "prohibited_regular"; label: "End task"
                enabledState: !!page.sel.key && !page.sel.kernel && page.sel.kind !== 0
                onClicked: page.endSelected()
            }
            CmdButton {
                iconName: "leaf_one_regular"; label: "Efficiency mode"
                enabledState: !!page.sel.key && !page.sel.kernel && page.sel.kind !== 0 && !String(page.sel.key).startsWith("w:")
                onClicked: page.efficiencySelected()
            }
            CmdButton {
                id: more
                iconName: "more_horizontal_regular"; label: ""
                onClicked: viewMenu.openAt(more, 0, more.height, [
                    { text: "Group by type", checked: processModel.groupByType, action: () => { processModel.groupByType = !processModel.groupByType; win.appSettings.groupByType = processModel.groupByType } },
                    { text: "Expand all", action: () => processModel.expandAll(true) },
                    { text: "Collapse all", action: () => processModel.expandAll(false) },
                    { separator: true },
                    { text: "Refresh now", action: () => controller.refreshNow() }
                ])
            }
        }
        DataTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: processModel
            columns: page.columns
            headerValues: perf.header
            twoLineHeader: true
            sortColumn: processModel.sortColumn
            sortDesc: processModel.sortDescending
            selectedKey: processModel.selectedKey
            onSortRequested: (c) => processModel.sortBy(c)
            onToggleExpanded: (k) => processModel.toggleExpanded(k)
            onRowClicked: (i, r) => processModel.selectedKey = r.key
            onDeletePressed: page.endSelected()
            onRowDoubleClicked: (i, r) => { if (r.address && r.depth === 1) actions.switchTo(r.address) }
            onHeaderContextMenu: (x, y) => {
                const items = []
                for (const c of page.allColumns) {
                    if ((c.id === "gpu" || c.id === "gpuMem") && !controller.gpuAvailable)
                        continue
                    items.push({ text: c.title, checked: page.shown.indexOf(c.id) >= 0, action: () => page.toggleColumn(c.id) })
                }
                viewMenu.openAt(table, x, y, items)
            }
            onRowContextMenu: (i, r, x, y) => {
                const isApp = r.category === 0 && r.kind === 1
                const kernel = String(r.name).startsWith("Linux kernel")
                const items = []
                if (r.expandable)
                    items.push({ text: r.expanded ? "Collapse" : "Expand", action: () => processModel.toggleExpanded(r.key) })
                if ((isApp || r.depth === 1) && r.address)
                    items.push({ text: "Switch to", action: () => actions.switchTo(r.address) })
                items.push({ text: "End task", enabled: !kernel, action: () => page.endSelected() })
                items.push({ text: "Efficiency mode", checked: !!r.efficient, enabled: !kernel && !String(r.key).startsWith("w:"), action: () => page.efficiencySelected() })
                items.push({ separator: true })
                items.push({ text: "Go to details", enabled: !kernel, action: () => win.goToDetails(r.pid) })
                if (String(r.unit).endsWith(".service"))
                    items.push({ text: "Go to service", action: () => win.goToService(r.unit) })
                items.push({ text: "Open file location", enabled: !!r.exe, action: () => actions.openFileLocation(r.exe) })
                items.push({ text: "Search online", action: () => actions.searchOnline(r.procName || r.name) })
                items.push({ text: "Properties", enabled: !kernel, action: () => dialogs.properties(r) })
                viewMenu.openAt(table, x, y, items)
            }
        }
    }
    PopupMenu { id: viewMenu }
}
