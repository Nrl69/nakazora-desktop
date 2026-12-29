import QtQuick
import qs
import qs.components
import qs.services

// a page of the open section (and, quiet, a page on Home's map)
Rectangle {
    id: tab
    property string icon: ""
    property string label
    property bool on: false
    property bool quiet: false
    signal clicked()
    width: tabRow.implicitWidth + 24
    height: quiet ? 30 : 34
    radius: height / 2
    color: on ? Theme.primary : (tabArea.containsMouse ? Theme.containerHigh : (quiet ? Qt.alpha(Theme.containerHigh, 0.5) : Theme.container))
    Behavior on color { CAnim {} }
    Row {
        id: tabRow
        anchors.centerIn: parent
        spacing: 6
        Icon { visible: tab.icon !== ""; anchors.verticalCenter: parent.verticalCenter; text: tab.icon; size: 15; fill: 1; color: tab.on ? Theme.primaryText : Theme.text }
        Txt { anchors.verticalCenter: parent.verticalCenter; text: tab.label; font.pixelSize: tab.quiet ? 12 : 13; color: tab.on ? Theme.primaryText : Theme.text; elide: Text.ElideNone }
    }
    MouseArea { id: tabArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tab.clicked() }
}
