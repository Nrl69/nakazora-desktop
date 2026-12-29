import QtQuick
import Quickshell.Widgets
import qs
import qs.services

// Now-playing card (lock-screen style): the cover fills the card, title and artist centred on top,
// a pill play button with small previous/next beside it at the bottom. Click the cover = media centre.
ClippingRectangle {
    id: root
    property var player: Media.active
    property bool openOnClick: true
    radius: 22
    color: Theme.containerHigh

    Image {
        anchors.fill: parent
        source: root.player?.trackArtUrl ?? ""
        // fixed decode width (~1.5x the widest card, 428 px; both cards are wide, so width decides the crop).
        // Bound to the card size, it would be requested before the layout sizes the card and then requested again
        sourceSize.width: 640
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        // keep the old cover until the next track's is ready (so a skip doesn't flash the empty card)
        retainWhileLoading: true
        // fade in when a cover first arrives instead of popping; a retained swap keeps implicitWidth > 0
        opacity: status !== Image.Error && implicitWidth > 0 ? 1 : 0
        Behavior on opacity { Anim { spring: false; ms: 200 } }
    }
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.6) }
            GradientStop { position: 0.5; color: Qt.rgba(0, 0, 0, 0.18) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.6) }
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: root.openOnClick
        cursorShape: Qt.PointingHandCursor
        onClicked: Panels.open = "player"
    }
    Column {
        anchors.top: parent.top
        anchors.topMargin: 12
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - 28
        Txt { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: root.player?.trackTitle || "Nothing playing"; color: "white"; font.pixelSize: 15; font.weight: Font.Bold }
        Txt { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: root.player?.trackArtist ?? ""; color: Qt.alpha("white", 0.8); font.pixelSize: 11 }
    }
    Row {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 12
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 10
        // small dark circle so the icon stays readable on bright covers
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 32; height: 32; radius: 16
            color: Qt.rgba(0, 0, 0, 0.45)
            opacity: root.player?.canGoPrevious ? 1 : 0.55
            Icon { anchors.centerIn: parent; text: "skip_previous"; size: 20; fill: 1; color: "white" }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.player?.previous() }
        }
        Rectangle {
            width: 64; height: 32; radius: 16
            color: Qt.alpha("white", 0.92)
            Icon { anchors.centerIn: parent; text: root.player?.isPlaying ? "pause" : "play_arrow"; fill: 1; color: "black"; size: 22 }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.player?.togglePlaying() }
        }
        // small dark circle so the icon stays readable on bright covers
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 32; height: 32; radius: 16
            color: Qt.rgba(0, 0, 0, 0.45)
            opacity: root.player?.canGoNext ? 1 : 0.55
            Icon { anchors.centerIn: parent; text: "skip_next"; size: 20; fill: 1; color: "white" }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.player?.next() }
        }
    }
}
