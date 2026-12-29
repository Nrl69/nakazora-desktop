import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

// Password prompt for programs asking for admin rights (polkit).
Item {
    id: root
    readonly property var flow: Panels.polkit.flow

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 8
        RowLayout {
            spacing: 8
            Icon { text: "lock"; color: Theme.primary; fill: 1 }
            Txt { text: "Authentication Required"; font.pixelSize: 17; font.weight: Font.DemiBold }
        }
        Txt { Layout.fillWidth: true; text: root.flow?.message ?? ""; wrapMode: Text.WordWrap; maximumLineCount: 2 }
        Txt { Layout.fillWidth: true; text: root.flow?.actionId ?? ""; font.pixelSize: 11; color: Theme.subtext }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 42
            radius: 14
            color: Theme.container
            border.width: root.flow?.failed ? 1 : 0
            border.color: Theme.error
            TextInput {
                SoftType {}
                id: pass
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                verticalAlignment: TextInput.AlignVCenter
                echoMode: (root.flow?.responseVisible ?? false) ? TextInput.Normal : TextInput.Password
                color: Theme.text
                font.family: Config.s.font
                font.pixelSize: 14
                focus: true
                Component.onCompleted: forceActiveFocus()
                Keys.onReturnPressed: { root.flow?.submit(text); text = ""; }
                Keys.onEscapePressed: root.flow?.cancelAuthenticationRequest()
                // placeholder on the same line as the text cursor (not pinned to the top of the field)
                Txt {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 2
                    text: (root.flow?.inputPrompt || "Password").replace(/:\s*$/, "")
                    color: Theme.subtext
                    font.pixelSize: 14
                    visible: !pass.text
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Txt {
                Layout.fillWidth: true
                text: root.flow?.supplementaryMessage ?? ""
                color: (root.flow?.supplementaryIsError ?? false) ? Theme.error : Theme.subtext
                font.pixelSize: 11
            }
            Rectangle {
                implicitWidth: 80; implicitHeight: 34; radius: 17; color: Theme.containerHigh
                Txt { anchors.centerIn: parent; text: "Cancel"; font.weight: Font.DemiBold }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.flow?.cancelAuthenticationRequest() }
            }
            Rectangle {
                implicitWidth: 120; implicitHeight: 34; radius: 17; color: Theme.primary
                Txt { anchors.centerIn: parent; text: "Authenticate"; font.weight: Font.DemiBold; color: Theme.primaryText }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.flow?.submit(pass.text); pass.text = ""; } }
            }
        }
    }
}
