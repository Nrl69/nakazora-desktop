pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.components
import qs.services

// Notification centre (the bell on the island): every kept notification, newest first.
// Click one = the app's default action; its buttons show under the text; drag right for options / to clear.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()

    // relative times ("5 min") only re-evaluate when `now` changes; minute precision needs no faster tick
    property date now: new Date()
    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: root.now = new Date()
    }
    function ago(t: var): string {
        if (!t)
            return "";
        const min = (root.now - t) / 60000;
        if (min < 1)
            return "now";
        if (min < 60)
            return Math.floor(min) + " min";
        if (min < 1440)
            return Math.floor(min / 60) + " h";
        return Qt.formatDate(t, Clock.dateFormat);
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Txt { text: "Notifications"; font.pixelSize: 17; font.weight: Font.DemiBold }
            Txt { text: Notifs.list.length > 0 ? Notifs.list.length : ""; font.pixelSize: 13; color: Theme.subtext; Layout.fillWidth: true }
            Rectangle {
                visible: Notifs.list.length > 0
                Layout.preferredHeight: 32
                Layout.preferredWidth: clearRow.implicitWidth + 24
                radius: 16
                color: ca.containsMouse ? Theme.containerHigh : Theme.container
                Behavior on color { CAnim {} }
                Row {
                    id: clearRow
                    anchors.centerIn: parent
                    spacing: 6
                    Icon { anchors.verticalCenter: parent.verticalCenter; text: "clear_all"; size: 16 }
                    Txt { anchors.verticalCenter: parent.verticalCenter; text: "Clear all"; font.pixelSize: 12; font.weight: Font.DemiBold }
                }
                MouseArea { id: ca; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.clear() }
            }
            IconButton {
                icon: Config.s.dnd ? "notifications_off" : "notifications"
                size: 32
                iconSize: 18
                active: Config.s.dnd
                onClicked: Config.s.dnd = !Config.s.dnd
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                anchors.fill: parent
                clip: true
                spacing: 6
                boundsBehavior: Flickable.StopAtBounds
                // ScriptModel diffs the array: only changed rows are created/destroyed and the
                // add/remove/displaced transitions below can run
                model: ScriptModel { values: Notifs.list; objectProp: "uid" }
                add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Config.animations ? 200 : 0; easing.type: Easing.OutCubic } }
                // none while animations are off (game mode): with a 0 ms remove transition Qt 6.12 keeps every
                // second row on screen when several go in the same frame ("Clear all", an app closing a few)
                remove: Config.animations ? removeT : null
                Transition { id: removeT; NumberAnimation { property: "opacity"; to: 0; duration: 150; easing.type: Easing.OutCubic } }
                displaced: Transition {
                    Anim { property: "y"; spring: false; ms: 250 }
                    // finish an interrupted add so a row is never left part-transparent
                    NumberAnimation { property: "opacity"; to: 1; duration: Config.animations ? 150 : 0 }
                }

                delegate: SwipeRow {
                    id: nd
                    required property var modelData
                    readonly property var actions: modelData.actions ?? []
                    // only when a click does something: restored history has no live notification behind it,
                    // and many apps send no "default" action (the click would just close the panel)
                    readonly property bool clickable: Notifs.arr(modelData.n?.actions).some(a => a.identifier === "default")
                        || typeof modelData.run === "function"
                    entry: modelData
                    width: ListView.view.width
                    height: body.implicitHeight + 20
                    color: clickable && hover.hovered ? Theme.containerHigh : Theme.container
                    onCleared: Notifs.dismiss(nd.modelData)

                    // a HoverHandler, not the MouseArea's containsMouse: that turns off over the buttons
                    HoverHandler { id: hover }

                    MouseArea {
                        id: rowArea
                        property bool wasOpen: false
                        anchors.fill: parent
                        cursorShape: nd.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                        // a click while the swipe options are showing only closes them (the press is read
                        // before SwipeRow's own tap handler starts snapping back)
                        onPressed: wasOpen = nd.open
                        onClicked: {
                            if (wasOpen) {
                                nd.snap(0);
                                return;
                            }
                            if (!nd.clickable)
                                return;
                            Notifs.invoke(nd.modelData, "default");
                            // the default action raises the app's window, which would sit under the panel
                            Panels.close();
                        }
                    }

                    RowLayout {
                        id: body
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 10

                        NotifIcon {
                            entry: nd.modelData
                            Layout.preferredWidth: 38
                            Layout.preferredHeight: 38
                            Layout.alignment: Qt.AlignTop
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignTop
                            spacing: 1
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Txt { Layout.fillWidth: true; text: nd.modelData.appName ?? ""; font.pixelSize: 11; color: Theme.subtext }
                                Txt { text: root.ago(nd.modelData.time); font.pixelSize: 11; color: Theme.subtext }
                            }
                            Txt { Layout.fillWidth: true; text: nd.modelData.summary ?? ""; font.weight: Font.DemiBold }
                            Txt {
                                Layout.fillWidth: true
                                visible: text !== ""
                                text: nd.modelData.body ?? ""
                                font.pixelSize: 12
                                color: Theme.subtext
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                            }
                            RowLayout {
                                visible: nd.actions.length > 0
                                Layout.fillWidth: true
                                Layout.topMargin: 6
                                spacing: 6
                                Repeater {
                                    model: nd.actions.slice(0, 3)
                                    Rectangle {
                                        id: btn
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 28
                                        radius: 14
                                        color: ba.containsMouse ? Theme.primary : Qt.alpha(Theme.text, 0.08)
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
                                            onClicked: Notifs.invoke(nd.modelData, btn.modelData.id)
                                        }
                                    }
                                }
                            }
                        }
                        Icon {
                            Layout.alignment: Qt.AlignTop
                            text: "close"
                            size: 16
                            color: Theme.subtext
                            MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.dismiss(nd.modelData) }
                        }
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                visible: Notifs.list.length === 0
                spacing: 10
                Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "notifications"; size: 48; color: Theme.subtext }
                Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "No notifications"; font.pixelSize: 14; color: Theme.subtext }
            }
        }
    }
}
