import QtQuick
import qs
import qs.components

// Pill button. primary = filled accent; danger = red text.
Rectangle {
    id: b
    property string text
    property string icon
    property bool primary: false
    property bool danger: false
    signal clicked()
    implicitWidth: row.implicitWidth + 26
    implicitHeight: 32
    radius: 16
    color: primary ? Theme.primary : (ma.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0.6))
    opacity: enabled ? 1 : 0.45
    Behavior on color { CAnim {} }
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6
        Icon { visible: b.icon !== ""; text: b.icon; size: 16; anchors.verticalCenter: parent.verticalCenter; color: b.primary ? Theme.primaryText : (b.danger ? Theme.error : Theme.text) }
        Txt { visible: b.text !== ""; text: b.text; font.pixelSize: 12; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter; color: b.primary ? Theme.primaryText : (b.danger ? Theme.error : Theme.text) }
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.clicked() }
}
