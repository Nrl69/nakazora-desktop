import QtQuick
import qs
import qs.components

// On/off switch. Bind `on`, handle `toggled()`.
Rectangle {
    id: swc
    property bool on
    signal toggled()
    width: 42; height: 24; radius: 12
    color: on ? Theme.primary : SLook.hover
    Behavior on color { CAnim {} }
    Rectangle {
        width: 18; height: 18; radius: 9; y: 3
        x: swc.on ? 21 : 3
        color: swc.on ? Theme.primaryText : Theme.subtext
        Behavior on x { Anim { spring: false; ms: 220 } }
        Behavior on color { CAnim {} }
    }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: swc.toggled() }
}
