import QtQuick
import qs
import qs.components

// On/off switch. Bind `on`, handle `toggled()`.
Rectangle {
    id: swc
    property bool on
    signal toggled()
    width: 46; height: 26; radius: 13
    color: on ? Theme.primary : Theme.containerHigh
    Behavior on color { CAnim {} }
    Rectangle {
        width: 20; height: 20; radius: 10; y: 3
        x: swc.on ? 23 : 3
        color: swc.on ? Theme.primaryText : Theme.subtext
        Behavior on x { Anim { spring: false; ms: 220 } }
    }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: swc.toggled() }
}
