import QtQuick
import qs

// A dot running along a track with the curve's easing (~1.4 s, 1 s pause, loops) while `playing`. The track
// extends (fainter) where the curve overshoots below 0 or above 1. Used by CurveEditor.
// Adapted from HyprMod (GPL-3.0).
Item {
    id: ep
    property real x1
    property real y1
    property real x2
    property real y2
    property bool playing: false
    property real prog: 0
    readonly property var span: {
        let lo = 0, hi = 1;
        for (let i = 0; i <= 100; i++) {
            const t = i / 100, u = 1 - t;
            const v = 3 * u * u * t * ep.y1 + 3 * u * t * t * ep.y2 + t * t * t;
            lo = Math.min(lo, v);
            hi = Math.max(hi, v);
        }
        return [lo, hi];
    }
    readonly property real dpad: 10
    function xAt(v) { return dpad + (v - span[0]) / ((span[1] - span[0]) || 1) * (width - 2 * dpad); }
    // Qt takes easing changes on the next start
    function replay() { if (playing) loopAnim.restart(); }
    implicitHeight: 36

    Rectangle {
        visible: ep.span[0] < 0 || ep.span[1] > 1
        x: ep.xAt(ep.span[0])
        width: ep.xAt(ep.span[1]) - x
        y: (ep.height - height) / 2
        height: 2
        radius: 1
        color: Qt.alpha(Theme.text, 0.15)
    }
    Rectangle {
        x: ep.xAt(0) - 3
        width: ep.xAt(1) - ep.xAt(0) + 6
        y: (ep.height - height) / 2
        height: 6
        radius: 3
        color: Theme.containerHigh
    }
    Rectangle {
        x: ep.xAt(ep.prog) - 6
        y: (ep.height - height) / 2
        width: 12
        height: 12
        radius: 6
        color: Theme.primary
    }
    SequentialAnimation {
        id: loopAnim
        loops: Animation.Infinite
        running: ep.playing
        NumberAnimation {
            target: ep
            property: "prog"
            from: 0
            to: 1
            duration: 1400
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [ep.x1, ep.y1, ep.x2, ep.y2, 1, 1]
        }
        PauseAnimation { duration: 1000 }
    }
}
