pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import qs
import qs.components
import qs.services

// The lock screen, small: the blurred desktop, and the card with the clock between its two columns.
Preview {
    id: pre
    wallpaper.visible: false
    SystemClock { id: now; precision: SystemClock.Minutes }

    MultiEffect {
        anchors.fill: parent
        source: pre.wallpaper
        autoPaddingEnabled: false
        blurEnabled: true
        blurMax: 32
        blur: Draft.s.lockBlur
        brightness: -0.28
        saturation: -0.1
    }

    component Card: Rectangle {
        property bool on
        property real tall
        width: 128
        height: on ? tall : 0
        radius: 9
        color: Qt.alpha("white", 0.08)
        opacity: on ? 1 : 0
        visible: opacity > 0
        clip: true
        Behavior on opacity { Anim { spring: false; ms: 260 } }
        Behavior on height { Anim { spring: false; ms: 260 } }
    }
    component Line: Rectangle { height: 3; radius: 1.5; color: Qt.alpha("white", 0.4) }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: 480
        height: parent.height - 32
        radius: 16
        color: Qt.rgba(0.02, 0.02, 0.025, 0.86)
        border.width: 1
        border.color: Qt.alpha("white", 0.08)
        readonly property real room: height - 28

        Column {
            x: 14; y: 14
            spacing: 8
            Card {
                on: Draft.s.lockSystem
                tall: Draft.s.lockMedia ? (card.room - 8) * 0.55 : card.room
                Icon { x: 10; y: 10; text: "terminal"; size: 14; color: "white" }
                Column { x: 10; y: 34; spacing: 7; Repeater { model: [84, 66, 96, 58]; Line { required property int modelData; width: modelData } } }
            }
            Card {
                on: Draft.s.lockMedia
                tall: Draft.s.lockSystem ? (card.room - 8) * 0.45 : card.room
                gradient: Gradient {
                    GradientStop { position: 0; color: Qt.alpha(Theme.primary, 0.45) }
                    GradientStop { position: 1; color: Qt.alpha("white", 0.06) }
                }
                Column {
                    anchors.centerIn: parent
                    spacing: 6
                    Line { anchors.horizontalCenter: parent.horizontalCenter; width: 60; color: "white" }
                    Line { anchors.horizontalCenter: parent.horizontalCenter; width: 40 }
                    Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "play_arrow"; size: 16; color: "white" }
                }
            }
        }

        Column {
            anchors.centerIn: parent
            spacing: 5
            Txt { anchors.horizontalCenter: parent.horizontalCenter; text: Qt.formatDateTime(now.date, Clock.time(false, Draft.s)); font.family: Draft.s.font; color: "white"; font.pixelSize: 26; font.weight: Font.Bold }
            Txt { anchors.horizontalCenter: parent.horizontalCenter; text: Qt.formatDateTime(now.date, "dddd d MMM"); font.family: Draft.s.font; color: Qt.alpha("white", 0.6); font.pixelSize: 11 }
            Item { width: 1; height: 4 }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 46; height: 46; radius: 23
                color: Qt.alpha("white", 0.1)
                Icon { anchors.centerIn: parent; text: "person"; size: 22; color: "white" }
            }
            Item { width: 1; height: 4 }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 132; height: 22; radius: 11
                color: Qt.alpha("white", 0.1)
                Icon { x: 7; anchors.verticalCenter: parent.verticalCenter; text: "lock"; size: 11; color: Qt.alpha("white", 0.6) }
            }
        }

        Column {
            x: card.width - width - 14; y: 14
            spacing: 8
            Card {
                on: Draft.s.lockResources
                tall: (card.room - 8) * 0.4
                Row {
                    anchors.centerIn: parent
                    spacing: 9
                    Repeater {
                        model: 3
                        Rectangle { width: 28; height: 28; radius: 14; color: "transparent"; border.width: 3; border.color: Qt.alpha("white", 0.45) }
                    }
                }
            }
            Card {
                on: Draft.s.lockNotifs
                tall: Draft.s.lockResources ? (card.room - 8) * 0.6 : card.room
                Icon { x: 10; y: 10; text: "notifications"; size: 14; color: "white" }
                Column { x: 10; y: 34; spacing: 7; Repeater { model: [92, 70, 84]; Line { required property int modelData; width: modelData } } }
            }
        }
    }
}
