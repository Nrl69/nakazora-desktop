import QtQuick
import QtQuick.Layouts

Item {
    id: page
    property bool active: false
    property string sortColumn: "cpuSec"
    property bool sortDesc: true
    property string selectedKey: ""
    onActiveChanged: if (active) history.refresh()

    readonly property var rows: {
        const list = history.apps.slice()
        const c = sortColumn, d = sortDesc
        list.sort((a, b) => {
            let r = 0
            if (c === "name") r = String(a.name).localeCompare(String(b.name))
            else r = (a[c] || 0) - (b[c] || 0)
            return d ? -r : r
        })
        return list
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            Layout.fillWidth: true
            title: "App history"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
        }
        Item {
            Layout.fillWidth: true
            implicitHeight: 34
            Text {
                x: 20
                anchors.verticalCenter: parent.verticalCenter
                text: "Resource usage since " + history.since + " for current user account."
                    + (history.timerInstalled ? "" : "  (The 5-minute recorder is not installed, so only use while this window is open is counted.)")
                color: Theme.text2
                font.family: Theme.font
                font.pixelSize: Theme.smallSize
            }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                text: "Delete usage history"
                color: Theme.accent
                font.family: Theme.font
                font.pixelSize: Theme.smallSize
                font.underline: delArea.containsMouse
                MouseArea { id: delArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: history.clear() }
            }
        }
        DataTable {
            Layout.fillWidth: true
            Layout.fillHeight: true
            jsRows: true
            keyRole: "id"
            model: page.rows
            selectedKey: page.selectedKey
            sortColumn: page.sortColumn
            sortDesc: page.sortDesc
            columns: [
                { id: "name", title: "Name", width: 320, role: "name" },
                { id: "cpu", title: "CPU time", width: 120, role: "cpuText", align: "right", sort: "cpuSec" },
                { id: "disk", title: "Disk", width: 120, role: "diskText", align: "right", sort: "disk" },
                { id: "net", title: "Network (TCP)", width: 130, role: "netText", align: "right", sort: "net" }
            ]
            onSortRequested: (c) => {
                if (c === page.sortColumn) page.sortDesc = !page.sortDesc
                else { page.sortColumn = c; page.sortDesc = c !== "name" }
            }
            onRowClicked: (i, r) => page.selectedKey = r.id
        }
        Text {
            Layout.fillWidth: true
            Layout.margins: 12
            Layout.leftMargin: 20
            wrapMode: Text.WordWrap
            text: "CPU time and disk are recorded every 5 minutes by the background recorder (a systemd user timer); network is counted only while this window is open and only for TCP. Kept for 30 days."
            color: Theme.text3
            font.family: Theme.font
            font.pixelSize: Theme.smallSize
        }
    }
    // keep the table current while the page is open (the recorder adds CPU time; this window adds network)
    Timer { interval: 30000; repeat: true; running: page.active; onTriggered: history.refresh() }
}
