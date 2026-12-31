import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings

// The line that folds and unfolds the rest of a card.
Item {
    id: head
    property string hint
    property bool open: false
    signal clicked()
    Layout.fillWidth: true
    implicitHeight: 44
    Rectangle { x: SLook.margin; width: parent.width - 2 * SLook.margin; height: 1; color: SLook.edge }
    Row {
        id: words
        x: SLook.margin
        anchors.verticalCenter: parent.verticalCenter
        spacing: 9
        Txt { id: name; text: head.open ? "Less" : "More"; color: area.containsMouse ? Theme.text : Theme.subtext }
        Txt {
            visible: !head.open
            width: Math.min(implicitWidth, head.width - name.width - 2 * SLook.margin - 40)
            text: head.hint
            color: Qt.alpha(Theme.subtext, 0.65)
        }
    }
    Icon {
        anchors.right: parent.right
        anchors.rightMargin: SLook.margin
        anchors.verticalCenter: parent.verticalCenter
        text: "expand_more"
        size: 17
        color: Theme.subtext
        rotation: head.open ? 180 : 0
        Behavior on rotation { Anim { spring: false; ms: 200 } }
    }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: head.clicked() }
}
