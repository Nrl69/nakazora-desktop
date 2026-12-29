pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.components
import qs.services

// Battery levels of attached devices (mouse, controller, headset...), one card each.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()

    readonly property var kindIcons: ({
        mouse: "mouse",
        keyboard: "keyboard",
        gamepad: "sports_esports",
        headset: "headphones",
        phone: "smartphone",
        speaker: "speaker"
    })

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            Txt { text: "Devices"; font.pixelSize: 17; font.weight: Font.DemiBold; Layout.fillWidth: true }
            IconButton { icon: "refresh"; size: 32; iconSize: 18; onClicked: Batteries.refresh() }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                anchors.fill: parent
                clip: true
                spacing: 6
                boundsBehavior: Flickable.StopAtBounds
                // the service rebuilds its list on every change; matching rows by id keeps the cards (and lets
                // the level bars animate) instead of recreating every one each time
                model: ScriptModel { values: Batteries.devices; objectProp: "id" }
                delegate: Rectangle {
                    id: card
                    required property var modelData
                    // a kept row's modelData is the object from when it was created: read the current one by id
                    readonly property var dev: Batteries.devices.find(d => d.id === modelData.id) ?? modelData
                    readonly property bool known: dev.percent >= 0
                    readonly property bool low: known && dev.percent <= 20 && !dev.charging
                    readonly property bool critical: known && dev.percent <= 15 && !dev.charging
                    width: ListView.view.width
                    height: 60
                    radius: 16
                    color: Theme.container

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 14
                        spacing: 12

                        Rectangle {
                            Layout.preferredWidth: 36
                            Layout.preferredHeight: 36
                            radius: 18
                            color: Theme.containerHigh
                            Icon {
                                anchors.centerIn: parent
                                text: root.kindIcons[card.dev.kind] ?? "battery_4"
                                size: 18
                                color: Theme.text
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Txt { Layout.fillWidth: true; text: card.dev.name; font.weight: Font.DemiBold }
                                Txt {
                                    visible: text !== ""
                                    text: !card.known ? "No reading yet" : card.dev.full ? "Full" : card.dev.charging ? "Charging" : ""
                                    font.pixelSize: 11
                                    color: Theme.subtext
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 6
                                radius: 3
                                color: Theme.containerHigh
                                Rectangle {
                                    height: parent.height
                                    radius: 3
                                    width: parent.width * Math.max(0, Math.min(100, card.dev.percent)) / 100
                                    color: card.critical ? Theme.error : Theme.primary
                                    Behavior on width { Anim { spring: false } }
                                    Behavior on color { CAnim {} }
                                }
                            }
                        }

                        Icon {
                            text: card.low ? "battery_alert" : Batteries.iconFor(card.dev.percent, card.dev.charging)
                            size: 16
                            color: card.low ? Theme.error : Theme.subtext
                        }
                        Txt {
                            Layout.preferredWidth: 38
                            horizontalAlignment: Text.AlignRight
                            text: card.known ? card.dev.percent + "%" : "—"
                            font.weight: Font.DemiBold
                            color: card.low ? Theme.error : Theme.text
                        }
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                visible: !Batteries.any
                spacing: 10
                Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "battery_unknown"; size: 48; color: Theme.subtext }
                Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "No devices with a battery"; font.pixelSize: 14; color: Theme.subtext }
            }
        }
    }
}
