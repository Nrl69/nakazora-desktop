import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

// Volume / brightness pop-up: the bar turns into a slider (icon · bar · percent).
// Drag or scroll on it to change the value; it stays open while the pointer is on it.
Item {
    id: root
    readonly property bool bright: Panels.osd === "brightness"
    readonly property real value: bright ? Math.max(0, Displays.focusedBrightness) : (Audio.muted ? 0 : Audio.volume)

    function setTo(f: real): void {
        // volume can be above 100% (scrolling the bar); the pop-up never pulls it down to 100% by itself
        f = Math.max(0, Math.min(bright ? 1 : Math.max(1, Audio.volume), f));
        if (bright)
            Displays.setBrightness(Displays.focusedName, Math.round(f * 100));
        else
            Audio.setVolume(f);   // also unmutes
        Panels.showOsd(Panels.osd);
    }

    HoverHandler {
        onHoveredChanged: Panels.osdHold = hovered
    }
    Component.onDestruction: Panels.osdHold = false

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 18
        spacing: 12
        Icon {
            text: root.bright ? (root.value > 0.5 ? "brightness_high" : "brightness_low")
                              : (Audio.muted ? "volume_off" : (Audio.volume > 0.5 ? "volume_up" : "volume_down"))
            size: 18
        }
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Rectangle {
                id: track
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: drag.pressed || drag.containsMouse ? 8 : 6
                radius: height / 2
                color: Theme.containerHigh
                Behavior on height { Anim { spring: false; ms: 120 } }
                Rectangle {
                    width: parent.width * Math.min(1, root.value)
                    height: parent.height
                    radius: parent.radius
                    color: Theme.primary
                    Behavior on width { enabled: !drag.pressed; Anim { spring: false; ms: 150 } }
                }
            }
            MouseArea {
                id: drag
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: m => root.setTo(m.x / width)
                onPositionChanged: m => { if (pressed) root.setTo(m.x / width); }
                onWheel: w => root.setTo(root.value + (w.angleDelta.y > 0 ? 0.05 : -0.05))
            }
        }
        Txt {
            text: Math.round(root.value * 100) + "%"
            font.pixelSize: 12
            font.features: { "tnum": 1 }
            color: Theme.subtext
            Layout.preferredWidth: 44
            horizontalAlignment: Text.AlignRight
        }
    }
}
