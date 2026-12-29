import QtQuick
import qs

// Springy morph curve (Material 3 "expressive spatial": small overshoot).
// Set `ms` for a custom length; everything drops to 0 when animations are off in settings.
NumberAnimation {
    property bool spring: true
    property int ms: Config.s.animSpeed
    duration: Config.animations ? ms : 0
    easing.type: Easing.BezierSpline
    easing.bezierCurve: spring ? [0.38, 1.21, 0.22, 1.0, 1, 1] : [0.2, 0, 0, 1, 1, 1]
}
