import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// A notification inside the island. Click = the app's default action (e.g. open the chat);
// its buttons (e.g. "Reply", "Mark as read") show as pills under the text.
Item {
    id: root
    readonly property var n: Notifs.current
    readonly property var actions: n?.actions ?? []

    // drag it to the right: a short drag shows options (Open, Mute app, Clear), a long one clears it;
    // drag it up: the pop-up goes away and the notification waits in the notification centre
    SwipeRow {
        id: swipe
        anchors.fill: parent
        entry: root.n
        color: "transparent"
        canSwipeUp: true
        onCleared: Notifs.dismiss(root.n)
        onSwipedUp: Notifs.hidePopup()

    // clicking the card (not a button): default action, then hide
    // (while the swipe options show, a click only closes them: read on press, before SwipeRow's own tap
    // handler starts closing them)
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        property bool wasOpen: false
        onPressed: wasOpen = swipe.open
        onClicked: {
            if (wasOpen)
                return;
            Notifs.invoke(root.n, "default");
            Notifs.hidePopup();
        }
    }

    ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            NotifIcon {
                entry: root.n
                Layout.preferredWidth: 44
                Layout.preferredHeight: 44
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Txt { Layout.fillWidth: true; text: root.n?.appName ?? ""; font.pixelSize: 11; color: Theme.subtext }
                Txt { Layout.fillWidth: true; text: root.n?.summary ?? ""; font.pixelSize: 14; font.weight: Font.DemiBold }
                Txt { Layout.fillWidth: true; text: root.n?.body ?? ""; visible: text !== ""; font.pixelSize: 12; color: Theme.subtext; textFormat: Text.PlainText }
            }
        }

        RowLayout {
            // centred in the card: same margin on both sides
            visible: root.actions.length > 0
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: root.actions.slice(0, 3)
                Rectangle {
                    id: btn
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    radius: 15
                    color: ba.containsMouse ? Theme.primary : Theme.containerHigh
                    Behavior on color { CAnim {} }
                    Txt {
                        anchors.centerIn: parent
                        width: parent.width - 16
                        horizontalAlignment: Text.AlignHCenter
                        text: btn.modelData.text
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: ba.containsMouse ? Theme.primaryText : Theme.text
                    }
                    MouseArea {
                        id: ba
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifs.invoke(root.n, btn.modelData.id)
                    }
                }
            }
        }
    }
    }
}
