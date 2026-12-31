import QtQuick
import qs
import qs.components

// Single-line text field. `text` is the committed value; edited() fires on Enter / focus loss.
// live: edited() fires on every keystroke instead (search boxes), and Esc sends escaped().
// savesOnLeave: a click anywhere else in the settings window counts as focus loss too (SettingsWindow.qml). Only for
// values that do no harm half-typed.
Rectangle {
    id: f
    property string text
    property string placeholder
    property bool mono: false
    property bool live: false
    property bool savesOnLeave: false
    property string icon              // on the left
    property string hint              // small, on the right
    signal edited(string text)
    signal escaped()
    function takeFocus(): void {
        input.forceActiveFocus();
        input.selectAll();
    }
    // takes what was typed without Enter
    function commit(): void {
        if (input.text !== text)
            edited(input.text);
    }
    // empties what was typed (`text` itself is only the committed value)
    function clear(): void {
        input.text = "";
    }
    width: 260
    height: SLook.control
    radius: SLook.radius
    color: SLook.field
    border.width: 1
    border.color: input.activeFocus ? Theme.primary : "transparent"
    Icon { visible: f.icon !== ""; x: 11; anchors.verticalCenter: parent.verticalCenter; text: f.icon; size: 16; color: Theme.subtext }
    Txt { visible: f.hint !== ""; anchors.right: parent.right; anchors.rightMargin: 11; anchors.verticalCenter: parent.verticalCenter; text: f.hint; font.pixelSize: 11; color: Qt.alpha(Theme.subtext, 0.7) }
    TextInput {
        SoftType {}
        id: input
        readonly property Item saves: f.savesOnLeave ? f : null
        anchors.fill: parent
        anchors.leftMargin: f.icon ? 35 : 10; anchors.rightMargin: f.hint ? 56 : 10
        verticalAlignment: TextInput.AlignVCenter
        text: f.text
        color: Theme.text
        font.family: f.mono ? Config.s.monoFont : Config.s.font
        font.pixelSize: 13
        clip: true
        selectByMouse: true
        onEditingFinished: f.commit()
        // textEdited, not textChanged: only the user's typing, so writing `text` from outside doesn't echo back
        onTextEdited: if (f.live) f.edited(text)
        // only live fields take Esc, so in every other field it still reaches the dialog or page around it;
        // an empty one lets it through too
        Keys.enabled: f.live
        Keys.onEscapePressed: e => {
            if (input.text === "")
                e.accepted = false;
            else
                f.escaped();
        }
        Txt { anchors.verticalCenter: parent.verticalCenter; visible: !input.text; text: f.placeholder; color: Theme.subtext }
    }
}
