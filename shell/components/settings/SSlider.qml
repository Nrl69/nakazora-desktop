import QtQuick
import qs
import qs.components

// Slider with a value read-out. Emits moved(v) while dragging (v already clamped and stepped).
Item {
    id: s
    property real value
    property real from: 0
    property real to: 100
    property real step: 1
    property string unit: ""
    property int decimals: step < 1 ? (step < 0.1 ? 2 : 1) : 0
    signal moved(real v)
    width: 260
    height: 30
    readonly property real frac: Math.max(0, Math.min(1, (value - from) / ((to - from) || 1)))

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - 70
        height: 6; radius: 3
        color: Theme.containerHigh
        Rectangle { width: parent.width * s.frac; height: parent.height; radius: 3; color: Theme.primary }
        Rectangle { x: parent.width * s.frac - 8; y: -5; width: 16; height: 16; radius: 8; color: Theme.primary }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -10
            cursorShape: Qt.PointingHandCursor
            preventStealing: true
            function upd(mx) {
                const f = Math.max(0, Math.min(1, (mx - 10) / track.width));
                let v = s.from + f * (s.to - s.from);
                v = Math.round(v / s.step) * s.step;
                s.moved(Number(v.toFixed(s.decimals)));
            }
            onPressed: m => upd(m.x)
            onPositionChanged: m => { if (pressed) upd(m.x); }
        }
    }
    Txt {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 62
        horizontalAlignment: Text.AlignRight
        text: Number(s.value).toFixed(s.decimals) + (s.unit ? " " + s.unit : "")
        color: Theme.subtext
        font.features: { "tnum": 1 }
    }
}
