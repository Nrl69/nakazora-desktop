import QtQuick
import qs

// One line of text that scrolls when it doesn't fit: it waits a moment, glides one full pass to the left
// (the text comes round again from the right), waits again. Still when it fits, while disabled or hidden,
// and when animations are off (then it is cut with "…").
Item {
    id: root
    property string text
    property color color: Theme.text
    property int pixelSize: 13
    property int weight: Font.Normal
    property real speed: 34          // px per second
    property int pause: 2500         // ms before each pass
    readonly property bool overflow: first.implicitWidth > width + 1
    readonly property bool scrolling: overflow && enabled && visible && Config.animations
    implicitWidth: first.implicitWidth
    implicitHeight: first.implicitHeight
    clip: true

    Row {
        id: strip
        spacing: 32
        anchors.verticalCenter: parent.verticalCenter
        Txt {
            id: first
            text: root.text
            color: root.color
            font.pixelSize: root.pixelSize
            font.weight: root.weight
            // cut with "…" only when it really doesn't fit and can't scroll: a width equal to its own
            // natural width makes Qt cut short titles too (sub-pixel rounding)
            width: root.overflow && !root.scrolling ? root.width : implicitWidth
            elide: root.overflow && !root.scrolling ? Text.ElideRight : Text.ElideNone
        }
        Txt {
            visible: root.scrolling
            text: root.text
            color: root.color
            font.pixelSize: root.pixelSize
            font.weight: root.weight
            elide: Text.ElideNone
        }
    }
    SequentialAnimation {
        id: pass
        running: root.scrolling
        loops: Animation.Infinite
        PauseAnimation { duration: root.pause }
        NumberAnimation {
            target: strip
            property: "x"
            from: 0
            to: -(first.implicitWidth + strip.spacing)
            duration: Math.max(1, (first.implicitWidth + strip.spacing) / root.speed * 1000)
        }
        onRunningChanged: if (!running) strip.x = 0
    }
    // a new song starts from the beginning
    onTextChanged: {
        strip.x = 0;
        if (pass.running)
            pass.restart();
    }
}
