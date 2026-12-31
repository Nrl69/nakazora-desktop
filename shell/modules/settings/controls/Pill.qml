import QtQuick
import qs
import qs.components
import qs.components.settings

// An entry of a list of names; a click takes it out or puts it in, as its icon says.
Rectangle {
    id: pill
    property alias text: pt.text
    property string icon: "close"
    property bool primary: false
    signal clicked()
    implicitWidth: words.implicitWidth + 20
    implicitHeight: 28
    radius: SLook.radius
    color: primary ? Theme.primary : (pm.containsMouse ? SLook.hover : SLook.field)
    Behavior on color { CAnim {} }
    Row {
        id: words
        anchors.centerIn: parent
        spacing: 7
        Txt { id: pt; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 12; color: pill.primary ? Theme.primaryText : Theme.text }
        Icon { anchors.verticalCenter: parent.verticalCenter; text: pill.icon; size: 12; color: pill.primary ? Theme.primaryText : Theme.subtext }
    }
    MouseArea { id: pm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pill.clicked() }
}
