pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// Lock screen: blurred still of the desktop with one card in the middle:
// left = system + media, centre = clock, avatar and password, right = resources + notifications.
// The arrangement follows the lock screen of Caelestia (GPL-3.0).
Item {
    id: root
    property var lockRoot
    property string shot

    focus: true
    Component.onCompleted: { forceActiveFocus(); Perf.users++; }
    Component.onDestruction: Perf.users--
    Keys.onPressed: e => {
        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
            lockRoot.submit();
        } else if (e.key === Qt.Key_Escape) {
            lockRoot.buffer = "";
        } else if (e.key === Qt.Key_Backspace) {
            lockRoot.buffer = (e.modifiers & Qt.ControlModifier) ? "" : lockRoot.buffer.slice(0, -1);
        } else if (e.text && /^[^\x00-\x1F\x7F]+$/.test(e.text)) {
            lockRoot.buffer += e.text;
        }
        e.accepted = true;
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }
    FileView {
        id: osRelease
        path: "/etc/os-release"
        readonly property string name: (text().match(/^NAME="?([^"\n]+)"?/m) ?? [, "Linux"])[1]
    }

    // background: the desktop still, lightly blurred and darkened so it stays recognisable
    Image {
        id: bg
        anchors.fill: parent
        source: root.shot
        property bool replaced: false   // no still: the wallpaper itself
        // decoded at half size: it is only shown blurred (saves ~3/4 of its memory)
        sourceSize: Qt.size(Math.round(width / 2), Math.round(height / 2))
        cache: false
        fillMode: Image.PreserveAspectCrop
        visible: false
        onStatusChanged: {
            if (status !== Image.Error)
                return;
            if (replaced)
                Wallpapers.unreadable = Wallpapers.current;
            replaced = true;
            source = Wallpapers.shown;
        }
    }
    MultiEffect {
        anchors.fill: parent
        source: bg
        autoPaddingEnabled: false   // full-screen background: no extra blur margin (Qt docs' advice)
        blurEnabled: true
        // blur/darken in together with the card, starting identical to the desktop it covers (any reverse of
        // card.appear on unlock follows automatically). Only uniforms change per frame: blurEnabled/blurMax stay fixed.
        blur: Config.s.lockBlur * card.appear
        blurMax: 48
        brightness: -0.28 * card.appear
        saturation: -0.1 * card.appear
    }

    // the card
    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width - 60, 1180)
        height: Math.min(parent.height - 80, 620)
        radius: 30
        color: Qt.rgba(0.02, 0.02, 0.025, 0.86)
        border.width: 1
        border.color: Qt.alpha("#ffffff", 0.05)
        // entrance (and exit while unlocking): rise 24 px + fade. A whole-pixel Translate instead of scale:
        // scaled NativeRendering text (the 132 px clock) renders soft/pixelated, and Qt's text shader snaps
        // glyphs to whole pixels, so a rounded offset keeps the text and the card moving together.
        transform: Translate { y: Math.round(24 * (1 - card.appear)) }
        opacity: appear
        property real appear: 0
        Component.onCompleted: appear = Qt.binding(() => root.lockRoot.state === "unlocking" ? 0 : 1)
        Behavior on appear { Anim { spring: false; ms: 350 } }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 16

            // ── left: system fetch + media
            ColumnLayout {
                Layout.preferredWidth: 310
                Layout.fillHeight: true
                spacing: 14
                visible: card.width > 900 && (Config.s.lockSystem || Config.s.lockMedia)
                Panel {
                    visible: Config.s.lockSystem
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 18
                        spacing: 14
                        RowLayout {
                            spacing: 8
                            Rectangle {
                                width: 26; height: 26; radius: 8; color: Qt.alpha("white", 0.08)
                                Icon { anchors.centerIn: parent; text: "terminal"; size: 15; color: "white" }
                            }
                            Txt { text: "fetch.sh"; color: "white"; font.family: Config.s.monoFont; font.weight: Font.Bold }
                        }
                        RowLayout {
                            spacing: 16
                            Image {
                                Layout.preferredWidth: 78
                                Layout.preferredHeight: 78
                                source: Qt.resolvedUrl("../../assets/nakazora.png")
                                sourceSize: Qt.size(156, 156)
                                smooth: true
                                fillMode: Image.PreserveAspectFit
                            }
                            ColumnLayout {
                                spacing: 4
                                Repeater {
                                    model: [["OS", osRelease.name], ["WM", "Hyprland"], ["USER", Quickshell.env("USER")], ["UP", root.uptime(Perf.s.uptime)]]
                                    RowLayout {
                                        required property var modelData
                                        spacing: 6
                                        Txt { text: parent.modelData[0]; color: Theme.primary; font.family: Config.s.monoFont; font.pixelSize: 12; Layout.preferredWidth: 40 }
                                        Txt { text: ": " + parent.modelData[1]; color: "white"; font.family: Config.s.monoFont; font.pixelSize: 12; Layout.preferredWidth: 140 }
                                    }
                                }
                            }
                        }
                        Item { Layout.fillHeight: true }
                        Row {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 10
                            Repeater {
                                model: [Theme.primary, Theme.secondary, Theme.tertiary, Theme.primaryContainer, Theme.primaryContainerText, Theme.error]
                                Rectangle { required property color modelData; width: 18; height: 18; radius: 9; color: modelData }
                            }
                        }
                    }
                }
                // media: the cover art fills the card. ClippingRectangle, not clip: plain clipping is
                // rectangular, so the picture's corners stuck out square past the card's rounded corners
                ClippingRectangle {
                    radius: 22
                    color: Qt.alpha("white", 0.035)
                    Layout.fillWidth: true
                    Layout.preferredHeight: Config.s.lockSystem ? 170 : -1
                    Layout.fillHeight: !Config.s.lockSystem
                    visible: Config.s.lockMedia && Media.active !== null
                    Image {
                        anchors.fill: parent
                        source: Media.active?.trackArtUrl ?? ""
                        sourceSize: Qt.size(620, 340)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.55) }
                            GradientStop { position: 0.5; color: Qt.rgba(0, 0, 0, 0.15) }
                            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.6) }
                        }
                    }
                    Column {
                        anchors.top: parent.top
                        anchors.topMargin: 12
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width - 28
                        Txt { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: Media.active?.trackTitle ?? ""; color: "white"; font.pixelSize: 14; font.weight: Font.Bold }
                        Txt { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: Media.active?.trackArtist ?? ""; color: Qt.alpha("white", 0.8); font.pixelSize: 11 }
                    }
                    Row {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 12
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 12
                        IconButton { icon: "skip_previous"; size: 32; bg: Qt.alpha("black", 0.35); fg: "white"; onClicked: Media.active.previous() }
                        Rectangle {
                            width: 58; height: 32; radius: 16
                            color: Qt.alpha("white", 0.9)
                            Icon { anchors.centerIn: parent; text: Media.active?.isPlaying ? "pause" : "play_arrow"; fill: 1; color: "black"; size: 20 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Media.active.togglePlaying() }
                        }
                        IconButton { icon: "skip_next"; size: 32; bg: Qt.alpha("black", 0.35); fg: "white"; onClicked: Media.active.next() }
                    }
                }
            }

            // ── centre: big clock, date, picture, password
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0
                Item { Layout.fillHeight: true; Layout.maximumHeight: 30 }
                // hours big, minutes smaller and raised
                Row {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 6
                    Txt {
                        text: Qt.formatDateTime(clock.date, Config.s.use24h ? (Config.s.leadingZero ? "HH" : "H") : (Config.s.leadingZero ? "hh" : "h"))
                        font.pixelSize: 132
                        font.weight: Font.Bold
                        font.features: { "tnum": 1 }
                        color: "white"
                    }
                    Column {
                        y: 22
                        spacing: 6
                        Txt {
                            text: Qt.formatDateTime(clock.date, "mm")
                            font.pixelSize: 64
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                            color: "white"
                        }
                        Rectangle {
                            visible: !Config.s.use24h && Config.s.ampm !== "hidden"
                            width: ampm.implicitWidth + 20; height: 34; radius: 10
                            color: Qt.alpha("white", 0.08)
                            Txt { id: ampm; anchors.centerIn: parent; text: Qt.formatDateTime(clock.date, Config.s.ampm === "lower" ? "ap" : "AP"); color: "white"; font.pixelSize: 20; font.weight: Font.DemiBold }
                        }
                    }
                }
                Txt {
                    Layout.alignment: Qt.AlignHCenter
                    text: Qt.formatDateTime(clock.date, "dddd • d MMM").toUpperCase()
                    font.pixelSize: 13
                    font.letterSpacing: 1.5
                    font.weight: Font.DemiBold
                    color: Qt.alpha("white", 0.85)
                }
                Item { Layout.preferredHeight: 18 }
                ClippingRectangle {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: 190
                    Layout.preferredHeight: 190
                    radius: 64
                    color: Qt.alpha("white", 0.08)
                    Image {
                        anchors.fill: parent
                        source: "file://" + Quickshell.env("HOME") + "/.face"
                        sourceSize: Qt.size(380, 380)
                        fillMode: Image.PreserveAspectCrop
                    }
                }
                // password field: lock icon · dots · enter
                Rectangle {
                    id: pill
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 18
                    Layout.preferredWidth: 300
                    Layout.preferredHeight: 44
                    radius: 22
                    color: Qt.alpha("white", 0.06)
                    border.width: 1
                    border.color: lockRoot.state === "wrong" ? Theme.error : Qt.alpha("white", 0.08)
                    Behavior on border.color { CAnim {} }
                    Icon {
                        anchors.left: parent.left; anchors.leftMargin: 16; anchors.verticalCenter: parent.verticalCenter
                        text: lockRoot.state === "checking" ? "hourglass_top" : "lock"
                        fill: 1
                        size: 17
                        color: Qt.alpha("white", 0.8)
                    }
                    Row {
                        // centred by an x binding (not anchors) so the row glides when a dot is added/removed
                        anchors.verticalCenter: parent.verticalCenter
                        x: Math.round((parent.width - width) / 2)
                        Behavior on x { Anim { spring: false; ms: 160 } }
                        spacing: 7
                        visible: lockRoot.buffer.length > 0
                        // 18 fixed dots shown by index: the model never changes, so the Repeater keeps its
                        // items and only the dot that appears pops in (hidden dots are skipped by the Row)
                        Repeater {
                            model: 18
                            Rectangle {
                                required property int index
                                readonly property bool shown: index < root.lockRoot.buffer.length
                                visible: shown
                                width: 8; height: 8; radius: 4; color: "white"
                                scale: shown ? 1 : 0
                                Behavior on scale { Anim { ms: 160 } }
                            }
                        }
                    }
                    Txt {
                        anchors.centerIn: parent
                        visible: lockRoot.buffer.length === 0
                        text: lockRoot.state === "checking" ? "Checking…" : lockRoot.state === "wrong" ? "Wrong password" : lockRoot.state === "error" ? "Authentication error" : "Enter password"
                        color: lockRoot.state === "wrong" ? Theme.error : Qt.alpha("white", 0.55)
                    }
                    Rectangle {
                        anchors.right: parent.right; anchors.rightMargin: 5; anchors.verticalCenter: parent.verticalCenter
                        width: 34; height: 34; radius: 17
                        color: lockRoot.buffer.length ? Theme.primary : "transparent"
                        Behavior on color { CAnim {} }
                        Icon { anchors.centerIn: parent; text: "arrow_forward"; size: 18; color: lockRoot.buffer.length ? Theme.primaryText : Qt.alpha("white", 0.4) }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: lockRoot.submit() }
                    }
                    // wrong password: a short decaying shake. The pill is placed by the ColumnLayout and has no
                    // horizontalCenter anchor, so animating anchors.horizontalCenterOffset never moved it.
                    property real shakeX: 0
                    transform: Translate { x: Math.round(pill.shakeX) }
                    SequentialAnimation {
                        id: shake
                        NumberAnimation { target: pill; property: "shakeX"; to: -10; duration: 50; easing.type: Easing.OutSine }
                        NumberAnimation { target: pill; property: "shakeX"; to: 8; duration: 90; easing.type: Easing.InOutSine }
                        NumberAnimation { target: pill; property: "shakeX"; to: -5; duration: 80; easing.type: Easing.InOutSine }
                        NumberAnimation { target: pill; property: "shakeX"; to: 2; duration: 70; easing.type: Easing.InOutSine }
                        NumberAnimation { target: pill; property: "shakeX"; to: 0; duration: 60; easing.type: Easing.InOutSine }
                    }
                }
                Item { Layout.fillHeight: true }
            }

            // ── right: resources + notifications
            ColumnLayout {
                Layout.preferredWidth: 310
                Layout.fillHeight: true
                spacing: 14
                visible: card.width > 900 && (Config.s.lockResources || Config.s.lockNotifs)
                Row {
                    visible: Config.s.lockResources
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 12
                    ResTile { frac: (Perf.s.cpu ?? 0) / 100; icon: "memory"; label: Perf.s.temp ? Math.round(Perf.s.temp) + "°C" : "" }
                    ResTile { frac: Perf.s.memTotal ? Perf.s.memUsed / Perf.s.memTotal : 0; icon: "memory_alt" }
                    ResTile {
                        readonly property var d: (Perf.s.disks ?? []).find(x => x.mount === "/")
                        frac: d ? d.used / d.size : 0; icon: "hard_drive"
                    }
                }
                Panel {
                    visible: Config.s.lockNotifs
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Txt { x: 16; y: 14; text: "Notifications"; color: Qt.alpha("white", 0.7); font.pixelSize: 12; font.family: Config.s.monoFont }
                    ListView {
                        anchors.fill: parent
                        anchors.margins: 14
                        anchors.topMargin: 40
                        clip: true
                        spacing: 6
                        model: Notifs.list
                        delegate: Rectangle {
                            id: nd
                            required property var modelData
                            width: ListView.view.width
                            height: 50
                            radius: 14
                            color: Qt.alpha("white", 0.06)
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 12
                                width: parent.width - 24
                                Txt { width: parent.width; text: nd.modelData.summary; color: "white"; font.weight: Font.DemiBold; font.pixelSize: 12 }
                                Txt { width: parent.width; text: nd.modelData.appName; color: Qt.alpha("white", 0.6); font.pixelSize: 11 }
                            }
                        }
                    }
                    // empty state, centred in the panel
                    Column {
                        visible: Notifs.list.length === 0
                        anchors.centerIn: parent
                        spacing: 8
                        Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "notifications_paused"; size: 40; color: Qt.alpha("white", 0.35) }
                        Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "No notifications"; color: Qt.alpha("white", 0.5); font.family: Config.s.monoFont }
                    }
                }
            }
        }
    }

    Connections {
        target: lockRoot
        function onStateChanged() {
            if (lockRoot.state === "wrong") shake.restart();
        }
    }

    function uptime(sec: real): string {
        if (!sec) return "…";
        const d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60);
        return (d ? d + "d " : "") + (h ? h + "h " : "") + m + "m";
    }

    component Panel: Rectangle {
        radius: 22
        color: Qt.alpha("white", 0.035)
    }
    // rounded tile that fills from the bottom with the value.
    // The label is drawn twice: white on the empty part, black clipped to the filled part.
    component ResTile: ClippingRectangle {
        id: bl
        property real frac
        property string icon
        property string label
        readonly property real f: Math.max(0, Math.min(1, frac))
        width: 88
        height: 88
        radius: 30
        color: Qt.alpha("white", 0.07)
        TileFace { anchors.centerIn: parent; c: "white"; tile: bl }
        Item {
            id: fill
            anchors.bottom: parent.bottom
            width: parent.width
            height: parent.height * bl.f
            clip: true
            Behavior on height { Anim { spring: false; ms: 600 } }
            Rectangle {
                anchors.bottom: parent.bottom
                width: bl.width; height: bl.height
                color: Qt.alpha("white", 0.8)
                TileFace { anchors.centerIn: parent; c: "black"; tile: bl }
            }
        }
    }
    component TileFace: Column {
        id: tf
        property color c
        property var tile
        spacing: 2
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 3
            Icon { anchors.verticalCenter: parent.verticalCenter; text: tf.tile.icon; size: 14; color: tf.c }
            Txt { anchors.verticalCenter: parent.verticalCenter; visible: tf.tile.label !== ""; text: tf.tile.label; font.pixelSize: 11; color: tf.c }
        }
        Txt { anchors.horizontalCenter: parent.horizontalCenter; text: Math.round(tf.tile.f * 100) + "%"; font.pixelSize: 22; font.weight: Font.Bold; color: tf.c }
    }
}
