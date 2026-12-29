import QtQuick
import QtQuick.Layouts

// Page title on the left, the page's commands on the right (Task Manager's command bar).
Item {
    id: bar
    property string title
    default property alias buttons: row.data
    implicitHeight: 56

    Text {
        x: 20
        anchors.verticalCenter: parent.verticalCenter
        text: bar.title
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: Theme.titleSize
        font.weight: Font.DemiBold
    }
    RowLayout {
        id: row
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4
    }
}
