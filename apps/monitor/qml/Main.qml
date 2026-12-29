import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore

Window {
    id: win
    width: 1240
    height: 820
    minimumWidth: 720
    minimumHeight: 480
    visible: true
    title: "Nakazora Monitor"
    color: Theme.bg

    Settings {
        id: settings
        property string theme: "system"
        property string startPage: "processes"
        property int updateSpeed: 1000
        property string memoryKind: "private"
        property bool askEfficiency: true
        property bool navExpanded: true
        property string processColumns: "status,cpu,mem,disk,net,gpu,gpuMem"
        property int columnsVersion: 1
        property string detailsColumns: "pid,status,user,cpu,mem,description"
        property string startupColumns: "publisher,status,impact"
        property bool groupByType: true
    }

    property string page: settings.startPage
    property alias appSettings: settings
    property string searchText: ""
    onPageChanged: controller.page = page

    Component.onCompleted: {
        // version 2 shows GPU memory by default: add it once to lists saved by version 1 (later removals are kept)
        if (settings.columnsVersion < 2) {
            const cols = settings.processColumns.split(",")
            if (cols.indexOf("gpuMem") < 0) {
                const at = cols.indexOf("gpu")
                cols.splice(at >= 0 ? at + 1 : cols.length, 0, "gpuMem")
                settings.processColumns = cols.join(",")
            }
            settings.columnsVersion = 2
        }
        Theme.mode = Qt.binding(() => settings.theme)
        controller.page = page
        processModel.memoryKind = settings.memoryKind
        detailsModel.memoryKind = settings.memoryKind
        usersModel.memoryKind = settings.memoryKind
        processModel.groupByType = settings.groupByType
        detailsModel.sortColumn = "name"
    }

    function goToDetails(pid) {
        page = "details"
        controller.refreshNow()
        detailsLoader.item.selectWhenReady(pid)
    }
    function goToService(unit) {
        page = "services"
        servicesLoader.item.select(unit)
    }
    function showError(text) { dialogs.error(text) }

    Dialogs { id: dialogs; anchors.fill: parent; z: 100 }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TitleBar {
            id: titleBar
            Layout.fillWidth: true
            onSearchChanged: (text) => {
                processModel.filter = text
                detailsModel.filter = text
                usersModel.filter = text
                win.searchText = text
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            NavRail {
                id: nav
                Layout.fillHeight: true
                current: win.page
                expanded: settings.navExpanded && win.width >= 1000
                onSelect: (p) => win.page = p
                onToggleExpanded: settings.navExpanded = !settings.navExpanded
            }

            // the page layer: a lighter panel with a rounded top-left corner, as in Windows 11
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                Rectangle {
                    anchors.fill: parent
                    anchors.rightMargin: -10
                    anchors.bottomMargin: -10
                    radius: 8
                    color: Theme.layer
                    border.color: Theme.layerBorder
                }

                // pages are made on first visit and then kept: unvisited pages cost no memory, visited ones switch instantly
                StackLayout {
                    id: stack
                    anchors.fill: parent
                    anchors.topMargin: 1
                    anchors.leftMargin: 1
                    readonly property var pages: ["processes", "performance", "history", "startup", "users", "details", "services", "settings"]
                    currentIndex: pages.indexOf(win.page)

                    PageLoader { name: "processes"; sourceComponent: Component { ProcessesPage { active: win.page === "processes" } } }
                    PageLoader { id: performanceLoader; name: "performance"; sourceComponent: Component { PerformancePage { active: win.page === "performance" } } }
                    PageLoader { name: "history"; sourceComponent: Component { AppHistoryPage { active: win.page === "history" } } }
                    PageLoader { name: "startup"; sourceComponent: Component { StartupPage { active: win.page === "startup"; filter: win.searchText } } }
                    PageLoader { name: "users"; sourceComponent: Component { UsersPage { active: win.page === "users" } } }
                    PageLoader { id: detailsLoader; name: "details"; sourceComponent: Component { DetailsPage { active: win.page === "details" } } }
                    PageLoader { id: servicesLoader; name: "services"; sourceComponent: Component { ServicesPage { active: win.page === "services"; filter: win.searchText } } }
                    PageLoader { name: "settings"; sourceComponent: Component { SettingsPage { active: win.page === "settings" } } }
                }
            }
        }
    }

    component PageLoader: Loader {
        property string name
        active: false
        asynchronous: false
        // made the first time the page is shown, kept afterwards
        readonly property bool shown: win.page === name
        onShownChanged: if (shown) active = true
        Component.onCompleted: if (shown) active = true
    }

    // Ctrl+Tab / Ctrl+Shift+Tab: next / previous page, Ctrl+F: search, Alt+N: run new task (as in Task Manager)
    Shortcut {
        sequences: ["Ctrl+Tab"]
        onActivated: nav.step(1)
    }
    Shortcut {
        sequences: ["Ctrl+Shift+Tab", "Ctrl+Backtab"]
        onActivated: nav.step(-1)
    }
    Shortcut {
        sequences: ["Ctrl+F", "Ctrl+E", "Alt+F"]
        onActivated: titleBar.focusSearch()
    }
    Shortcut {
        sequence: "Alt+N"
        onActivated: dialogs.runNewTask()
    }
    Shortcut {
        sequence: "F5"
        onActivated: controller.refreshNow()
    }
}
