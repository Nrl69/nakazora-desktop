import QtQuick
import qs
import qs.components
import qs.components.settings

// Text field that reports every keystroke, so a value typed right before pressing Apply is not lost.
// Looks the same as SField. Used by the window-rule editor, its rows and the window picker.
// Adapted from HyprMod (GPL-3.0).
Rectangle {
    id: lf
    property string text
    property string placeholder
    property bool mono: false
    signal edited(string text)
    // A custom value comes back as a number: "0.0", typed on the way to "0.05", returns as "0". The same number
    // must not replace what is being typed.
    onTextChanged: {
        if (!lfInput.activeFocus || text === "" || Number(lfInput.text) !== Number(text))
            lfInput.text = text;
    }
    implicitWidth: 200
    implicitHeight: SLook.control
    radius: SLook.radius
    color: SLook.field
    border.width: lfInput.activeFocus ? 1 : 0
    border.color: Theme.primary
    TextInput {
        SoftType {}
        id: lfInput
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        verticalAlignment: TextInput.AlignVCenter
        Component.onCompleted: text = lf.text
        color: Theme.text
        font.family: lf.mono ? Config.s.monoFont : Config.s.font
        font.pixelSize: 13
        clip: true
        selectByMouse: true
        onTextEdited: lf.edited(text)
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            visible: !lfInput.text && !lfInput.activeFocus
            text: lf.placeholder
            color: Theme.subtext
        }
    }
}
