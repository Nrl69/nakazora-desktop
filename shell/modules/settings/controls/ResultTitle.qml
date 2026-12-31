import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// heading of a block in the search results; with a target it opens that page
Item {
    id: rt
    property string text
    property int target: -1
    signal opened(int page)
    Layout.fillWidth: true
    implicitHeight: 18
    Txt { x: 4; anchors.verticalCenter: parent.verticalCenter; text: rt.text; font.pixelSize: 12; font.weight: Font.DemiBold; color: area.containsMouse ? Theme.text : Theme.subtext }
    MouseArea { id: area; anchors.fill: parent; enabled: rt.target >= 0; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: rt.opened(rt.target) }
}
