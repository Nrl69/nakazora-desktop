import QtQuick
import QtQuick.Layouts
import qs

// Control-centre tile: round icon + title + subtitle; accent filled when on.
Rectangle {
    id: root
    property string icon
    property string title
    property string subtitle
    property bool on: false
    property bool enabled_: true
    signal clicked()
    signal rightClicked()

    implicitHeight: 58
    radius: height / 2
    color: on ? Theme.primary : (area.containsMouse ? Theme.containerHigh : Theme.container)
    opacity: enabled_ || on ? 1 : 0.5
    Behavior on color { CAnim {} }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 12
        spacing: 10
        Rectangle {
            Layout.preferredWidth: 40
            Layout.preferredHeight: 40
            radius: 20
            color: root.on ? Qt.alpha(Theme.primaryText, 0.12) : Theme.containerHigh
            Behavior on color { CAnim {} }   // the circle fades together with the tile and its text
            Icon {
                anchors.centerIn: parent
                text: root.icon
                fill: 1
                color: root.on ? Theme.primaryText : Theme.text
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Txt {
                Layout.fillWidth: true
                text: root.title
                font.pixelSize: 14
                font.weight: Font.DemiBold
                color: root.on ? Theme.primaryText : Theme.text
            }
            Txt {
                Layout.fillWidth: true
                text: root.subtitle
                visible: text !== ""
                font.pixelSize: 11
                color: root.on ? Qt.alpha(Theme.primaryText, 0.75) : Theme.subtext
            }
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: root.enabled_ ? Qt.PointingHandCursor : Qt.ArrowCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: m => {
            if (!root.enabled_) return;
            if (m.button === Qt.RightButton) root.rightClicked();
            else root.clicked();
        }
    }
}
