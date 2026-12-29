import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

// heading of a block in the search results; with a target it opens that page
Item {
    id: rt
    property string icon
    property string text
    property int target: -1
    signal opened(int page)
    readonly property color tint: rtm.containsMouse ? Theme.primary : Theme.subtext
    Layout.fillWidth: true
    implicitHeight: 24
    Row {
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
        Icon { anchors.verticalCenter: parent.verticalCenter; text: rt.icon; size: 16; color: rt.tint }
        Txt { anchors.verticalCenter: parent.verticalCenter; text: rt.text; font.pixelSize: 13; font.weight: Font.DemiBold; color: rt.tint }
        Icon { visible: rt.target >= 0; anchors.verticalCenter: parent.verticalCenter; text: "chevron_right"; size: 14; color: rt.tint }
    }
    MouseArea { id: rtm; anchors.fill: parent; enabled: rt.target >= 0; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: rt.opened(rt.target) }
}
