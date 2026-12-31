import QtQuick
import qs
import qs.components
import qs.components.settings

// Text field like SField, plus: typing(t) on every keystroke, commit() to take uncommitted text (used before
// Save, which does not move focus), sync() to show the bound value again. Used by CurveEditor and LeafRow.
// Adapted from HyprMod (GPL-3.0).
Rectangle {
    id: ef
    property string text
    property string placeholder
    property bool mono: false
    signal edited(string text)
    signal typing(string text)
    function commit(): void {
        if (inp.text !== ef.text) ef.edited(inp.text);
        ef.sync();
    }
    function sync(): void {
        inp.text = Qt.binding(() => ef.text);
    }
    implicitWidth: 260
    implicitHeight: SLook.control
    radius: SLook.radius
    color: SLook.field
    border.width: inp.activeFocus ? 1 : 0
    border.color: Theme.primary
    TextInput {
        SoftType {}
        id: inp
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        verticalAlignment: TextInput.AlignVCenter
        text: ef.text
        color: Theme.text
        font.family: ef.mono ? Config.s.monoFont : Config.s.font
        font.pixelSize: 13
        clip: true
        selectByMouse: true
        onEditingFinished: ef.commit()
        onTextEdited: ef.typing(inp.text)
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            visible: !inp.text && !inp.activeFocus
            text: ef.placeholder
            color: Theme.subtext
        }
    }
}
