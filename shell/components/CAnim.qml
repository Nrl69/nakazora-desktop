import QtQuick
import qs

ColorAnimation {
    duration: Config.animations ? Math.round(Config.s.animSpeed / 2) : 0
    easing.type: Easing.BezierSpline
    easing.bezierCurve: [0.2, 0, 0, 1, 1, 1]
}
