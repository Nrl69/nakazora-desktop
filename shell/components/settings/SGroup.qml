import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// Rounded card that stacks settings rows. Put SRow-based items inside.
Rectangle {
    default property alias rows: inner.data
    property string title: ""
    Layout.fillWidth: true
    implicitHeight: inner.implicitHeight + (title ? 34 : 8)
    radius: 22
    color: Theme.container
    Txt {
        visible: parent.title !== ""
        x: 18; y: 12
        text: parent.title
        font.pixelSize: 12
        font.weight: Font.DemiBold
        color: Theme.subtext
    }
    ColumnLayout {
        id: inner
        anchors.fill: parent
        anchors.margins: 4
        anchors.topMargin: parent.title ? 30 : 4
        spacing: 0
    }
}
