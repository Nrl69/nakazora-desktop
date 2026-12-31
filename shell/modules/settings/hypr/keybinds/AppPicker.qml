// The list of apps for "Open an app" on the Keybinds page (../KeybindsPage.qml).
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.components
import qs.components.settings

SDialog {
    id: dlg
    signal picked(var app)
    title: "Which app?"
    acceptText: ""

    property string query: ""
    readonly property var apps: visible ? DesktopEntries.applications.values.filter(a => !a.noDisplay && a.name.toLowerCase().includes(query.trim().toLowerCase()))
                                              .sort((a, b) => a.name.localeCompare(b.name)) : []
    onVisibleChanged: {
        if (!visible)
            return;
        query = "";
        search.focusInput();
    }
    function pick(app) {
        close();
        picked(app);
    }

    LiveField {
        id: search
        Layout.fillWidth: true
        glyph: "search"
        placeholder: "Search apps…"
        text: dlg.query
        onEdited: t => dlg.query = t
        onAccepted: if (dlg.apps.length) dlg.pick(dlg.apps[0])
    }
    ListView {
        Layout.fillWidth: true
        implicitHeight: 380
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: dlg.apps
        delegate: Rectangle {
            id: entry
            required property var modelData
            width: ListView.view.width
            height: 46
            radius: SLook.radius
            color: area.containsMouse ? SLook.field : "transparent"
            RowLayout {
                anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                spacing: 12
                IconImage {
                    implicitSize: 26
                    source: Theme.icon(entry.modelData.icon, "application-x-executable")
                }
                Txt { Layout.fillWidth: true; text: entry.modelData.name }
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: dlg.pick(entry.modelData)
            }
        }
    }
}
