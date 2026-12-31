// Text field that reports every keystroke (SField only commits on Enter / focus loss). Used by the
// Keybinds page (../KeybindsPage.qml), BindEditor.qml and ArgRow.qml.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import qs
import qs.components
import qs.components.settings

Rectangle {
    id: lf
    property string text
    property string placeholder
    property bool mono: false
    property string glyph: ""
    property bool bad: false
    signal edited(string text)
    signal accepted()
    function focusInput() {
        lfInput.forceActiveFocus();
    }
    implicitWidth: 240
    implicitHeight: SLook.control
    radius: SLook.radius
    color: SLook.field
    border.width: lfInput.activeFocus || lf.bad ? 1 : 0
    border.color: lf.bad ? Theme.error : Theme.primary
    Icon {
        visible: lf.glyph !== ""
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        text: lf.glyph
        size: 16
        color: Theme.subtext
    }
    TextInput {
        SoftType {}
        id: lfInput
        anchors.fill: parent
        anchors.leftMargin: lf.glyph !== "" ? 32 : 10
        anchors.rightMargin: 10
        verticalAlignment: TextInput.AlignVCenter
        text: lf.text
        color: Theme.text
        selectionColor: Theme.primary
        selectedTextColor: Theme.primaryText
        font.family: lf.mono ? Config.s.monoFont : Config.s.font
        font.pixelSize: 13
        clip: true
        selectByMouse: true
        onTextEdited: lf.edited(lfInput.text)
        onAccepted: lf.accepted()
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            visible: !lfInput.text && !lfInput.activeFocus
            text: lf.placeholder
            font.family: lf.mono ? Config.s.monoFont : Config.s.font
            color: Theme.subtext
        }
    }
}
