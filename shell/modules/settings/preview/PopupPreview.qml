import QtQuick
import qs
import qs.components
import qs.services

// Notifications and Media: what comes out of the island, with a sample inside. When the setting on the page keeps it
// in, the bar shows instead, and the pointer brings out what still comes when it is on the bar.
Preview {
    id: pre
    readonly property bool media: page === "Media"
    HoverHandler { id: over }

    MiniIsland {
        open: pre.media ? Draft.s.musicPeek || (Draft.s.hoverMedia && over.hovered) : !Draft.s.dnd
        card: pre.media ? Qt.size(Draft.s.musicLyrics ? 560 : 400, 116) : Qt.size(460, 76)

        // a notification
        Row {
            visible: !pre.media
            x: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Rectangle {
                width: 44; height: 44; radius: 12
                color: Draft.containerHigh
                Icon { anchors.centerIn: parent; text: "download"; size: 20 }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                Txt { text: "Downloads"; font.family: Draft.s.font; font.pixelSize: 11; color: Theme.subtext }
                Txt { text: "Download finished"; font.family: Draft.s.font; font.pixelSize: 14; font.weight: Font.DemiBold }
            }
        }

        // a song
        Item {
            visible: pre.media
            anchors.fill: parent
            anchors.margins: 18
            Rectangle {
                id: cover
                width: 80; height: 80; radius: 14
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.primary }
                    GradientStop { position: 1; color: Draft.containerHigh }
                }
                Icon { anchors.centerIn: parent; text: "music_note"; size: 26; color: Theme.primaryText }
            }
            Column {
                anchors.left: cover.right
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Txt { text: "Song title"; font.family: Draft.s.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                Txt { text: "Artist"; font.family: Draft.s.font; font.pixelSize: 12; color: Theme.subtext }
                // still bars: there is no music to move them
                Row {
                    visible: Draft.s.musicBars
                    height: 18
                    spacing: 2
                    Repeater {
                        model: [6, 12, 8, 14]
                        Rectangle { required property int modelData; anchors.bottom: parent.bottom; width: 3; height: modelData; radius: 1.5; color: Theme.primary }
                    }
                }
            }
            Column {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 220
                spacing: 6
                opacity: Draft.s.musicLyrics ? 1 : 0
                Behavior on opacity { Anim { spring: false; ms: 200 } }
                Txt { text: "The line before"; font.family: Draft.s.font; font.pixelSize: 12; color: Qt.alpha(Theme.text, 0.35) }
                Txt { text: "The line being sung"; font.family: Draft.s.font; font.pixelSize: 14; font.weight: Font.DemiBold }
                Txt { text: "The line after it"; font.family: Draft.s.font; font.pixelSize: 12; color: Qt.alpha(Theme.text, 0.35) }
            }
        }
    }
}
