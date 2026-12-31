import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// A card that stacks settings rows (SRow), with an optional title above it.
ColumnLayout {
    id: grp
    default property alias rows: inner.data
    property alias content: inner
    property string title: ""
    Layout.fillWidth: true
    spacing: 8
    Txt {
        visible: grp.title !== ""
        Layout.leftMargin: 4
        text: grp.title
        font.pixelSize: 12
        font.weight: Font.DemiBold
        color: Theme.subtext
    }
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: inner.implicitHeight
        radius: SLook.cardRadius
        color: SLook.card
        border.width: 1
        border.color: SLook.edge
        ColumnLayout {
            id: inner
            width: parent.width
            spacing: 0
        }
    }
}
