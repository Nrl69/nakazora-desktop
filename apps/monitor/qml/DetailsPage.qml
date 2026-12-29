import QtQuick
import QtQuick.Layouts

Item {
    id: page
    property bool active: false
    readonly property var sel: detailsModel.selected
    property int pendingPid: 0

    function selectWhenReady(pid) {
        pendingPid = pid
        tryPending()
    }
    function tryPending() {
        if (!pendingPid)
            return
        const row = detailsModel.rowOfPid(pendingPid)
        if (row >= 0) {
            detailsModel.selectPid(pendingPid)
            table.positionAt(row)
            pendingPid = 0
        }
    }
    Connections {
        target: detailsModel
        function onRowsInserted() { page.tryPending() }
        function onModelReset() { page.tryPending() }
    }

    readonly property var allColumns: [
        { id: "pid", title: "PID", width: 76, role: "pid", align: "right" },
        { id: "status", title: "Status", width: 110, role: "status" },
        { id: "user", title: "User name", width: 110, role: "userName" },
        { id: "cpu", title: "CPU", width: 70, role: "cpuText", align: "right" },
        { id: "cpuTime", title: "CPU time", width: 100, role: "cpuTimeText", align: "right" },
        { id: "mem", title: "Memory (own)", width: 120, role: "memText", align: "right" },
        { id: "rss", title: "Working set (memory)", width: 150, role: "rssText", align: "right" },
        { id: "peak", title: "Peak working set (memory)", width: 180, role: "peakText", align: "right" },
        { id: "pss", title: "Memory (fair share)", width: 140, role: "pssText", align: "right" },
        { id: "swap", title: "Swap", width: 90, role: "swapText", align: "right" },
        { id: "commit", title: "Commit size", width: 110, role: "commitText", align: "right" },
        { id: "threads", title: "Threads", width: 80, role: "threads", align: "right" },
        { id: "priority", title: "Base priority", width: 110, role: "priorityText" },
        { id: "nice", title: "Nice", width: 60, role: "nice", align: "right", sort: "priority" },
        { id: "ioRead", title: "I/O read bytes", width: 120, role: "ioReadText", align: "right" },
        { id: "ioWrite", title: "I/O write bytes", width: 120, role: "ioWriteText", align: "right" },
        { id: "disk", title: "Disk", width: 90, role: "diskText", align: "right" },
        { id: "net", title: "Network (TCP)", width: 110, role: "netText", align: "right" },
        { id: "gpu", title: "GPU", width: 64, role: "gpuText", align: "right" },
        { id: "gpuMem", title: "Dedicated GPU memory", width: 160, role: "gpuMemText", align: "right" },
        { id: "unit", title: "Unit (cgroup)", width: 220, role: "unit", dim: true },
        { id: "exe", title: "Image path name", width: 280, role: "exe", dim: true, sort: "description" },
        { id: "cmdline", title: "Command line", width: 360, role: "cmdline", dim: true },
        { id: "description", title: "Description", width: 200, role: "description", dim: true }
    ]
    property var shown: win.appSettings.detailsColumns.split(",")
    readonly property var columns: {
        const list = [{ id: "name", title: "Name", width: 220, role: "name" }]
        for (const c of allColumns)
            if (shown.indexOf(c.id) >= 0 && (controller.gpuAvailable || (c.id !== "gpu" && c.id !== "gpuMem")))
                list.push(c)
        return list
    }
    function toggleColumn(id) {
        const s = shown.slice()
        const i = s.indexOf(id)
        if (i >= 0) s.splice(i, 1); else s.push(id)
        win.appSettings.detailsColumns = s.join(",")
    }

    function endSelected(tree) {
        const s = sel
        if (!s.key || s.kernel)
            return
        dialogs.confirmEnd(s.name, tree, () => {
            const e = actions.endProcesses(detailsModel.targetsOf(s.key, tree))
            if (e.length) win.showError(e)
        })
    }
    function setPriority(level) {
        const s = sel
        dialogs.confirmPriority(s.name, level, () => {
            const e = actions.setPriority(s.pid, s.start, level)
            if (e.length) win.showError(e)
            controller.refreshNow()
        })
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            Layout.fillWidth: true
            title: "Details"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
            CmdButton { iconName: "prohibited_regular"; label: "End task"; enabledState: !!page.sel.key && !page.sel.kernel; onClicked: page.endSelected(false) }
            CmdButton { iconName: "info_regular"; label: "Properties"; enabledState: !!page.sel.key && !page.sel.kernel; onClicked: dialogs.properties(page.sel) }
        }
        DataTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: detailsModel
            columns: page.columns
            sortColumn: detailsModel.sortColumn
            sortDesc: detailsModel.sortDescending
            selectedKey: detailsModel.selectedKey
            onSortRequested: (c) => detailsModel.sortBy(c)
            onRowClicked: (i, r) => detailsModel.selectedKey = r.key
            onDeletePressed: page.endSelected(false)
            onHeaderContextMenu: (x, y) => {
                const items = [{ text: "Select columns", enabled: false }, { separator: true }]
                for (const c of page.allColumns)
                    if (controller.gpuAvailable || (c.id !== "gpu" && c.id !== "gpuMem"))
                        items.push({ text: c.title, checked: page.shown.indexOf(c.id) >= 0, action: () => page.toggleColumn(c.id) })
                menu.minWidth = 260
                menu.openAt(table, x, Math.min(y, 40), items)
            }
            onRowContextMenu: (i, r, x, y) => {
                const kernel = String(r.name).startsWith("Linux kernel")
                const allowed = actions.allowedPriorities()
                const cur = r.priority
                const names = ["Realtime", "High", "Above normal", "Normal", "Below normal", "Low"]
                const prio = []
                for (let l = 0; l < 6; ++l) {
                    const level = l
                    prio.push({ text: names[l], checked: cur === l, enabled: allowed[l] && !kernel, action: () => page.setPriority(level) })
                }
                menu.minWidth = 220
                const items = [
                    { text: "End task", enabled: !kernel, action: () => page.endSelected(false) },
                    { text: "End process tree", enabled: !kernel, action: () => page.endSelected(true) },
                    { separator: true },
                    { text: "Efficiency mode", checked: r.efficient, enabled: !kernel, action: () => {
                        const turnOn = !r.efficient
                        const apply = () => { const e = actions.setEfficiency(r.pid, r.start, turnOn); if (e.length) win.showError(e); controller.refreshNow() }
                        if (turnOn && win.appSettings.askEfficiency) dialogs.confirmEfficiency(r.name, apply); else apply()
                    } },
                    { text: "Set priority", submenu: prio, enabled: !kernel },
                    { text: "Set affinity", enabled: !kernel, action: () => dialogs.affinity(r) },
                    { separator: true },
                    { text: "Open file location", enabled: !!r.exe, action: () => actions.openFileLocation(r.exe) },
                    { text: "Search online", action: () => actions.searchOnline(r.procName) },
                    { text: "Properties", enabled: !kernel, action: () => dialogs.properties(r) }
                ]
                if (String(r.unit).endsWith(".service"))
                    items.push({ text: "Go to service(s)", action: () => win.goToService(r.unit) })
                menu.openAt(table, x, y, items)
            }
        }
    }
    PopupMenu { id: menu }
}
