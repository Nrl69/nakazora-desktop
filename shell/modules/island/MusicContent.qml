pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Mpris
import qs
import qs.components
import qs.services

// The music card (in the style of Apple's Dynamic Island), which is also the media centre: cover,
// title with the quality badge right after it (when the player reports it), artist · album,
// the time line, shuffle / back / play-pause / next / repeat, and synced lyrics on the right
// (Settings → Media).
// It opens for a moment on a new song, while the pointer is on the song in the bar, and as the media centre
// (Super+K, or the cover in the hover card next to the clock: `panel`). A click on the card opens the
// player's own window.
Item {
    id: root
    property bool panel: false
    // the music player (or, for the media centre, whatever plays: a video in a browser too)
    readonly property var player: Media.music ?? (panel ? Media.active : null)
    readonly property var quality: Media.qualityOf(player)
    readonly property var lyrics: Media.lyricsOf(player)
    readonly property bool showLyrics: Config.s.musicLyrics && (lyrics?.synced ?? false)

    focus: panel
    Keys.onEscapePressed: Panels.close()
    Keys.onSpacePressed: player?.togglePlaying()
    Keys.onLeftPressed: if (player?.canSeek) player.seek(-5)
    Keys.onRightPressed: if (player?.canSeek) player.seek(5)

    // the time line ticks four times a second while the card is open and the song plays
    property real pos: player?.position ?? 0
    readonly property real len: player?.length ?? 0
    onPlayerChanged: pos = player?.position ?? 0
    Timer {
        running: root.player?.isPlaying ?? false
        interval: 250
        repeat: true
        onTriggered: root.pos = root.player?.position ?? 0
    }
    Connections {
        target: root.player
        function onPositionChanged() { root.pos = root.player.position; }
        function onTrackTitleChanged() { root.pos = root.player.position; }
    }
    function fmt(s: real): string {
        s = Math.max(0, Math.floor(s));
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }
    function openApp(): void {
        Media.openApp(player);
        Panels.musicPeek = false;
        Panels.close();
    }

    // coming in: the cover grows into place and the rest follows a moment later (the island itself
    // springs open around it)
    property real enter: 0
    property real enterLate: 0
    Component.onCompleted: {
        enterAnim.start();
    }
    ParallelAnimation {
        id: enterAnim
        Anim { target: root; property: "enter"; from: 0; to: 1; ms: Math.round(Config.s.animSpeed * 1.1) }
        SequentialAnimation {
            PauseAnimation { duration: Config.animations ? 70 : 0 }
            Anim { target: root; property: "enterLate"; from: 0; to: 1; spring: false; ms: Math.round(Config.s.animSpeed * 0.8) }
        }
    }

    // a click on the card (not on a control) opens the player's window
    MouseArea {
        anchors.fill: parent
        z: -1
        cursorShape: Qt.PointingHandCursor
        onClicked: root.openApp()
    }

    RowLayout {
        anchors.fill: parent
        anchors.margins: 18
        anchors.topMargin: 16
        anchors.bottomMargin: 12
        spacing: 22

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // cover · title [quality] / artist · album
            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                ClippingRectangle {
                    // as tall as the room above the time line
                    Layout.preferredWidth: 84
                    Layout.preferredHeight: 84
                    radius: 16
                    color: Theme.containerHigh
                    scale: 0.7 + 0.3 * root.enter
                    opacity: Math.min(1, root.enter * 1.4)
                    Image {
                        anchors.fill: parent
                        source: root.player?.trackArtUrl ?? ""
                        sourceSize: Qt.size(168, 168)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        retainWhileLoading: true   // the old cover stays until the new one is ready
                        opacity: status !== Image.Error && implicitWidth > 0 ? 1 : 0
                        Behavior on opacity { Anim { spring: false; ms: 200 } }
                    }
                    Icon { anchors.centerIn: parent; visible: !root.player?.trackArtUrl; text: "music_note"; size: 34; color: Theme.subtext }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.openApp() }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    opacity: root.enterLate
                    transform: Translate { x: 10 * (1 - root.enterLate) }
                    // the title, and the quality right after it ("Title  ALAC 16/48")
                    Item {
                        id: titleRow
                        Layout.fillWidth: true
                        implicitHeight: title.implicitHeight
                        Marquee {
                            id: title
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, titleRow.width - (badge.visible ? badge.width + 8 : 0))
                            text: root.player?.trackTitle || "Nothing playing"
                            pixelSize: 17
                            weight: Font.Bold
                        }
                        Rectangle {
                            id: badge
                            visible: root.quality !== null
                            x: title.width + 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: qrow.implicitWidth + 10
                            height: 18
                            radius: 5
                            // hi-res (above CD quality, or DSD) in the accent colour, lossy ones quieter
                            readonly property color tint: root.quality?.hires ? Theme.primary : (root.quality?.lossless ? Theme.text : Theme.subtext)
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.alpha(tint, root.quality?.lossless ? 0.55 : 0.35)
                            Row {
                                id: qrow
                                anchors.centerIn: parent
                                spacing: 4
                                Txt { text: root.quality?.codec ?? ""; font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 0.3; color: badge.tint }
                                Txt { visible: text !== ""; text: root.quality?.detail ?? ""; font.pixelSize: 10; color: Qt.alpha(badge.tint, 0.75); font.features: { "tnum": 1 } }
                            }
                        }
                    }
                    Marquee {
                        Layout.fillWidth: true
                        text: [root.player?.trackArtist ?? "", root.player?.trackAlbum ?? ""].filter(x => x).join("  ·  ")
                        pixelSize: 14
                        color: Theme.subtext
                    }
                }
            }

            // elapsed · time line · left
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                opacity: root.enterLate
                Txt { text: root.fmt(root.pos); font.pixelSize: 12; color: Theme.subtext; font.features: { "tnum": 1 }; Layout.preferredWidth: Math.max(34, implicitWidth) }
                Rectangle {
                    id: line
                    Layout.fillWidth: true
                    height: 6
                    radius: 3
                    color: Qt.alpha(Theme.text, 0.16)
                    readonly property real frac: root.len > 0 ? Math.max(0, Math.min(1, root.pos / root.len)) : 0
                    Rectangle { width: parent.width * line.frac; height: parent.height; radius: 3; color: Qt.alpha(Theme.text, 0.75) }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -8
                        enabled: !!(root.player?.canSeek && root.player?.positionSupported && root.len > 0)
                        cursorShape: Qt.PointingHandCursor
                        onClicked: m => {
                            root.player.position = Math.max(0, Math.min(1, (m.x - 8) / line.width)) * root.len;
                            root.pos = root.player.position;
                        }
                    }
                }
                Txt { text: root.len > 0 ? "-" + root.fmt(root.len - root.pos) : ""; font.pixelSize: 12; color: Theme.subtext; font.features: { "tnum": 1 }; Layout.preferredWidth: Math.max(40, implicitWidth); horizontalAlignment: Text.AlignRight }
            }

            // shuffle · back · play/pause · next · repeat
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 34
                opacity: root.enterLate
                Toggle {
                    icon: "shuffle"
                    on: root.player?.shuffle ?? false
                    enabled: root.player?.shuffleSupported ?? false
                    onClicked: root.player.shuffle = !root.player.shuffle
                }
                Control { icon: "fast_rewind"; size: 30; enabled: root.player?.canGoPrevious ?? false; onClicked: root.player?.previous() }
                Control { icon: root.player?.isPlaying ? "pause" : "play_arrow"; size: 38; onClicked: root.player?.togglePlaying() }
                Control { icon: "fast_forward"; size: 30; enabled: root.player?.canGoNext ?? false; onClicked: root.player?.next() }
                Toggle {
                    readonly property var loop: root.player?.loopState ?? MprisLoopState.None
                    icon: loop === MprisLoopState.Track ? "repeat_one" : "repeat"
                    on: loop !== MprisLoopState.None
                    enabled: root.player?.loopSupported ?? false
                    onClicked: root.player.loopState = loop === MprisLoopState.None ? MprisLoopState.Playlist : loop === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None
                }
            }
        }

        // synced lyrics: the line being sung, the one before (faint) and the next
        Item {
            id: lyr
            visible: root.showLyrics
            Layout.preferredWidth: 220
            Layout.fillHeight: true
            opacity: root.enterLate
            clip: true
            readonly property int at: Media.lyricIndex(root.lyrics, root.pos + 0.25)
            readonly property var lines: root.lyrics?.lines ?? []
            function lineText(i: int): string {
                return i >= 0 && i < lines.length ? lines[i].text : "";
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                spacing: 6
                Txt { width: parent.width; text: lyr.lineText(lyr.at - 1); font.pixelSize: 12; color: Qt.alpha(Theme.text, 0.35); wrapMode: Text.WordWrap; maximumLineCount: 2 }
                Txt {
                    id: cur
                    width: parent.width
                    text: lyr.at < 0 ? "♪" : (lyr.lineText(lyr.at) || "♪")
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    // each new line slides up into place
                    transform: Translate { id: curShift }
                    onTextChanged: lineIn.restart()
                    SequentialAnimation {
                        id: lineIn
                        PropertyAction { target: curShift; property: "y"; value: 8 }
                        PropertyAction { target: cur; property: "opacity"; value: 0.3 }
                        ParallelAnimation {
                            Anim { target: curShift; property: "y"; to: 0; ms: 260 }
                            Anim { target: cur; property: "opacity"; to: 1; spring: false; ms: 220 }
                        }
                    }
                }
                Txt { width: parent.width; text: lyr.lineText(lyr.at + 1); font.pixelSize: 12; color: Qt.alpha(Theme.text, 0.55); wrapMode: Text.WordWrap; maximumLineCount: 2 }
            }
        }
    }

    // a small on/off control (shuffle, repeat): lit when on, faint when the player can't do it
    component Toggle: Item {
        id: tg
        property string icon
        property bool on
        signal clicked()
        implicitWidth: 30
        implicitHeight: 30
        opacity: enabled ? 1 : 0.3
        Icon {
            anchors.centerIn: parent
            text: tg.icon
            size: 18
            color: tg.on ? Theme.text : Qt.alpha(Theme.text, 0.45)
            scale: ta.pressed ? 0.86 : 1
            Behavior on scale { Anim { ms: 160 } }
        }
        Rectangle {
            visible: tg.on
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            width: 4; height: 4; radius: 2
            color: Theme.text
        }
        MouseArea { id: ta; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tg.clicked() }
    }

    // a filled control drawn as shapes (the icon font only has outline player icons): rounded triangles
    // for play / back / next, two rounded bars for pause. No background, like Apple's; it dims when pressed.
    component Control: Item {
        id: c
        property string icon
        property int size: 30
        signal clicked()
        implicitWidth: size + 14
        implicitHeight: size + 8
        opacity: enabled ? 1 : 0.35
        Item {
            id: g
            anchors.centerIn: parent
            width: c.size
            height: c.size
            scale: ca.pressed ? 0.86 : 1
            opacity: ca.containsMouse ? 1 : 0.9
            Behavior on scale { Anim { ms: 160 } }
            readonly property real s: c.size
            // pause: two rounded bars
            Row {
                visible: c.icon === "pause"
                anchors.centerIn: parent
                spacing: g.s * 0.2
                Repeater {
                    model: 2
                    Rectangle { width: g.s * 0.27; height: g.s * 0.86; radius: g.s * 0.08; color: Theme.text }
                }
            }
            // play: one triangle; back / next: two, pointing the way they go
            Shape {
                id: shp
                visible: c.icon !== "pause"
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                readonly property int count: c.icon === "play_arrow" ? 1 : 2
                readonly property bool back: c.icon === "fast_rewind"
                Tri { idx: 0; s: g.s; count: shp.count; back: shp.back }
                Tri { idx: 1; s: g.s; count: shp.count; back: shp.back }
            }
        }
        MouseArea { id: ca; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: c.clicked() }
    }
    // one rounded triangle of a control: the whole icon for play, one of two side by side for back / next
    component Tri: ShapePath {
        property int idx
        property real s
        property int count
        property bool back
        readonly property bool on: idx < count
        readonly property real w: count === 1 ? s * 0.74 : s * 0.5
        readonly property real x0: count === 1 ? s * 0.2 : idx * s * 0.5
        readonly property real tipX: back ? x0 : x0 + w
        readonly property real baseX: back ? x0 + w : x0
        readonly property real top: s * (count === 1 ? 0.1 : 0.16)
        strokeColor: on ? Theme.text : "transparent"
        fillColor: on ? Theme.text : "transparent"
        strokeWidth: s * 0.1
        joinStyle: ShapePath.RoundJoin
        startX: baseX
        startY: top
        PathLine { x: tipX; y: s / 2 }
        PathLine { x: baseX; y: s - top }
        PathLine { x: baseX; y: top }
    }
}
