pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import qs
import qs.components
import qs.services

// Volume mixer (click the volume icon): output device, master volume, one slider per app, microphone.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()

    property bool pickingOutput: false
    property bool pickingInput: false
    readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)
    // apps playing sound, by node type: Quickshell flags playback streams as sinks too, so an
    // `isStream && !isSink` test would list apps' RECORDING streams (their microphone capture) instead
    readonly property var streams: Pipewire.nodes.values.filter(n => n.type === PwNodeType.AudioOutStream && n.audio)
    readonly property var sources: Pipewire.nodes.values.filter(n => n.type === PwNodeType.AudioSource && n.audio)
    readonly property PwNode source: Pipewire.defaultAudioSource
    // (a node's `audio` is only filled in once it is tracked, so this can't wait for it: the mic section
    // would never show)
    readonly property bool hasSource: source !== null

    // unbound nodes keep stale (or no) volume, mute and properties: hold every node this panel shows
    PwObjectTracker { objects: root.streams }
    PwObjectTracker { objects: root.source ? [root.source] : [] }

    function appName(n: var): string {
        const p = n.properties ?? {};
        return p["application.name"] || n.description || n.name;
    }
    // streams rarely carry an icon name (browsers don't): fall back to the app's .desktop icon, then its name
    function appIcon(n: var): string {
        const p = n.properties ?? {};
        const own = p["application.icon-name"] || "";
        if (own) {
            const s = Quickshell.iconPath(own, true);
            if (s)
                return s;
        }
        const app = p["application.name"] || "";
        if (!app)
            return "";
        const d = DesktopEntries.heuristicLookup(app);
        if (d?.icon)
            return d.icon.startsWith("/") || d.icon.includes("://") ? Theme.icon(d.icon, "") : Quickshell.iconPath(d.icon, true);
        return Quickshell.iconPath(app.toLowerCase(), true);
    }
    // like Audio.setVolume: dragging a muted slider unmutes it, or the drag would do nothing audible
    function setNodeVolume(n: var, v: real): void {
        if (!n?.audio)
            return;
        n.audio.muted = false;
        n.audio.volume = Math.max(0, Math.min(1, v));
    }
    function pct(v: real): string {
        return Math.round(v * 100) + "%";
    }

    Flickable {
        anchors.fill: parent
        anchors.margins: 16
        clip: true
        contentHeight: col.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        // only scroll when it overflows, so a slightly vertical slider drag never turns into a flick
        interactive: contentHeight > height

        ColumnLayout {
            id: col
            width: parent.width
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                Txt { text: "Volume mixer"; font.pixelSize: 17; font.weight: Font.DemiBold; Layout.fillWidth: true }
            }

            // ── output ──
            Txt { text: "Output"; font.pixelSize: 12; color: Theme.subtext }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 44
                radius: height / 2
                color: om.containsMouse || root.pickingOutput ? Theme.containerHigh : Theme.container
                Behavior on color { CAnim {} }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 10
                    Icon { text: "speaker"; size: 18; color: Theme.subtext }
                    Txt { Layout.fillWidth: true; text: Audio.sinkName }
                    Icon {
                        text: "expand_more"
                        size: 18
                        color: Theme.subtext
                        rotation: root.pickingOutput ? 180 : 0
                        Behavior on rotation { Anim { spring: false; ms: 200 } }
                    }
                }
                MouseArea {
                    id: om
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pickingOutput = !root.pickingOutput
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                visible: root.pickingOutput
                spacing: 2
                Txt {
                    visible: root.sinks.length === 0
                    text: "No output devices"
                    font.pixelSize: 12
                    color: Theme.subtext
                    leftPadding: 8
                }
                Repeater {
                    model: root.sinks
                    Rectangle {
                        id: sinkRow
                        required property var modelData
                        readonly property bool on: modelData === Pipewire.defaultAudioSink
                        Layout.fillWidth: true
                        implicitHeight: 38
                        radius: 12
                        color: on ? Theme.primary : (sm.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0))
                        Behavior on color { CAnim {} }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8
                            Icon { text: sinkRow.on ? "check_circle" : "speaker"; size: 16; fill: 1; color: sinkRow.on ? Theme.primaryText : Theme.subtext }
                            Txt {
                                Layout.fillWidth: true
                                text: sinkRow.modelData.nickname || sinkRow.modelData.description || sinkRow.modelData.name
                                font.pixelSize: 12
                                color: sinkRow.on ? Theme.primaryText : Theme.text
                            }
                        }
                        MouseArea {
                            id: sm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Pipewire.preferredDefaultAudioSink = sinkRow.modelData; root.pickingOutput = false; }
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Slider {
                    Layout.fillWidth: true
                    icon: Audio.muted ? "volume_off" : "volume_up"
                    value: Audio.muted ? 0 : Audio.volume
                    onMoved: v => Audio.setVolume(v)
                }
                Txt {
                    Layout.preferredWidth: 40
                    horizontalAlignment: Text.AlignRight
                    text: root.pct(Audio.volume)
                    font.pixelSize: 12
                    color: Theme.subtext
                }
                IconButton {
                    icon: Audio.muted ? "volume_off" : "volume_up"
                    size: 36
                    iconSize: 18
                    fg: Audio.muted ? Theme.error : Theme.text
                    onClicked: Audio.toggleMute()
                }
            }

            // ── apps ──
            Txt { text: "Apps"; font.pixelSize: 12; color: Theme.subtext; Layout.topMargin: 4 }
            Txt {
                visible: root.streams.length === 0
                text: "No apps are playing sound"
                color: Theme.subtext
                leftPadding: 8
            }
            Repeater {
                // ScriptModel diffs the list, so a stream starting or stopping doesn't rebuild the other rows
                // (and cut off a drag in progress)
                model: ScriptModel { values: root.streams }
                Rectangle {
                    id: app
                    required property var modelData
                    readonly property bool muted: modelData.audio?.muted ?? false
                    readonly property real volume: modelData.audio?.volume ?? 0
                    readonly property string iconSrc: root.appIcon(modelData)
                    readonly property string media: modelData.properties?.["media.name"] ?? ""
                    Layout.fillWidth: true
                    implicitHeight: appCol.implicitHeight + 20
                    radius: 18
                    color: Theme.container
                    ColumnLayout {
                        id: appCol
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Item {
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                IconImage {
                                    id: appImg
                                    anchors.fill: parent
                                    implicitSize: 28
                                    visible: app.iconSrc !== ""
                                    source: app.iconSrc
                                    asynchronous: true
                                }
                                // a .desktop file's absolute icon path isn't checked for existence (theme names are)
                                Icon {
                                    anchors.centerIn: parent
                                    visible: app.iconSrc === "" || appImg.status === Image.Error
                                    text: "apps"
                                    size: 20
                                    color: Theme.primary
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                Txt { Layout.fillWidth: true; text: root.appName(app.modelData); font.weight: Font.DemiBold }
                                Txt {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: app.media
                                    textFormat: Text.PlainText
                                    font.pixelSize: 11
                                    color: Theme.subtext
                                }
                            }
                            Txt {
                                Layout.preferredWidth: 40
                                horizontalAlignment: Text.AlignRight
                                text: root.pct(app.volume)
                                font.pixelSize: 12
                                color: Theme.subtext
                            }
                            IconButton {
                                icon: app.muted ? "volume_off" : "volume_up"
                                size: 30
                                iconSize: 16
                                // the default resting colour is the card's own colour: it would vanish into it
                                bg: Theme.containerHigh
                                fg: app.muted ? Theme.error : Theme.text
                                onClicked: if (app.modelData.audio) app.modelData.audio.muted = !app.muted
                            }
                        }
                        Slider {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            value: app.muted ? 0 : app.volume
                            onMoved: v => root.setNodeVolume(app.modelData, v)
                        }
                    }
                }
            }

            // ── microphone ──
            Txt { text: "Microphone"; font.pixelSize: 12; color: Theme.subtext; Layout.topMargin: 4 }
            Txt {
                visible: !root.hasSource
                text: "No microphone"
                color: Theme.subtext
                leftPadding: 8
            }
            // which mic apps get by default (like the output picker above)
            Rectangle {
                Layout.fillWidth: true
                visible: root.hasSource
                implicitHeight: 44
                radius: 14
                color: im.containsMouse || root.pickingInput ? Theme.containerHigh : Theme.container
                Behavior on color { CAnim {} }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 12
                    spacing: 10
                    Icon { text: "mic"; size: 18; color: Theme.text }
                    Txt { Layout.fillWidth: true; text: root.source?.nickname || root.source?.description || root.source?.name || "" }
                    Icon {
                        text: "expand_more"
                        size: 18
                        color: Theme.subtext
                        rotation: root.pickingInput ? 180 : 0
                        Behavior on rotation { Anim {} }
                    }
                }
                MouseArea {
                    id: im
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pickingInput = !root.pickingInput
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                visible: root.pickingInput
                spacing: 2
                Repeater {
                    model: root.sources
                    Rectangle {
                        id: srcRow
                        required property var modelData
                        readonly property bool on: modelData === Pipewire.defaultAudioSource
                        Layout.fillWidth: true
                        implicitHeight: 38
                        radius: 12
                        color: on ? Theme.primary : (srm.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0))
                        Behavior on color { CAnim {} }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8
                            Icon { text: srcRow.on ? "check_circle" : "mic"; size: 16; fill: 1; color: srcRow.on ? Theme.primaryText : Theme.subtext }
                            Txt {
                                Layout.fillWidth: true
                                text: srcRow.modelData.nickname || srcRow.modelData.description || srcRow.modelData.name
                                font.pixelSize: 12
                                color: srcRow.on ? Theme.primaryText : Theme.text
                            }
                        }
                        MouseArea {
                            id: srm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Pipewire.preferredDefaultAudioSource = srcRow.modelData; root.pickingInput = false; }
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.hasSource
                spacing: 8
                Slider {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    icon: "mic"
                    value: root.source?.audio?.muted ? 0 : (root.source?.audio?.volume ?? 0)
                    onMoved: v => root.setNodeVolume(root.source, v)
                }
                Txt {
                    Layout.preferredWidth: 40
                    horizontalAlignment: Text.AlignRight
                    text: root.pct(root.source?.audio?.volume ?? 0)
                    font.pixelSize: 12
                    color: Theme.subtext
                }
                // no crossed-out mic in the icon set: a muted mic shows in the error colour instead
                IconButton {
                    icon: "mic"
                    size: 36
                    iconSize: 18
                    fg: root.source?.audio?.muted ? Theme.error : Theme.text
                    onClicked: if (root.source?.audio) root.source.audio.muted = !root.source.audio.muted
                }
            }
        }
    }
}
