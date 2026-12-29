import QtQuick
import qs
import qs.components
import qs.services

SettingRow {
    id: ts
    property string key
    Txt { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: ts.label }
    Rectangle {
        anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
        width: 300; height: 34; radius: 12; color: Theme.containerHigh
        TextInput {
            SoftType {}
            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            text: Config.s[ts.key]
            color: Theme.text
            font.family: Config.s.font
            font.pixelSize: 13
            clip: true
            onEditingFinished: Config.s[ts.key] = text
        }
    }
}
