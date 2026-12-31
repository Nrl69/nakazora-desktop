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
    property real shown: 1            // the read-out is the value times this (0.55 shown as 55 %)
    property int decimals: step * shown < 1 ? (step * shown < 0.1 ? 2 : 1) : 0
    property string readout: Number((s.value * s.shown).toFixed(s.decimals)) + (s.unit ? " " + s.unit : "")
    signal moved(real v)
    width: 206
    height: 30
    readonly property real frac: Math.max(0, Math.min(1, (value - from) / ((to - from) || 1)))

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - 66
        height: 4; radius: 2
        color: SLook.hover
        Rectangle { width: parent.width * s.frac; height: parent.height; radius: 2; color: Theme.primary }
        Rectangle { x: parent.width * s.frac - 8; y: -6; width: 16; height: 16; radius: 8; color: Theme.primary }
        MouseArea {
            anchors.fill: parent
            anchors.margins: -10
            cursorShape: Qt.PointingHandCursor
            preventStealing: true
            function upd(mx) {
                const f = Math.max(0, Math.min(1, (mx - 10) / track.width));
                let v = s.from + f * (s.to - s.from);
                v = Math.min(s.to, Math.round(v / s.step) * s.step);
                s.moved(Number(v.toFixed(s.step < 1 ? 3 : 0)));
            }
            onPressed: m => upd(m.x)
            onPositionChanged: m => { if (pressed) upd(m.x); }
        }
    }
    Txt {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 56
        horizontalAlignment: Text.AlignRight
        text: s.readout
        color: Theme.subtext
        font.features: { "tnum": 1 }
    }
}
