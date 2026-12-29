import QtQuick
import qs
import qs.components

// Single-line text field. `text` is the committed value; edited() fires on Enter / focus loss.
// live: edited() fires on every keystroke instead (search boxes), and Esc sends escaped().
Rectangle {
    id: f
    property string text
    property string placeholder
    property bool mono: false
    property bool live: false
    signal edited(string text)
    signal escaped()
    function takeFocus(): void {
        input.forceActiveFocus();
        input.selectAll();
    }
    // empties what was typed (`text` itself is only the committed value)
    function clear(): void {
        input.text = "";
    }
    width: 260
    height: 34
    radius: 12
    color: Theme.containerHigh
    border.width: input.activeFocus ? 1 : 0
    border.color: Theme.primary
    TextInput {
        SoftType {}
        id: input
        anchors.fill: parent
        anchors.leftMargin: 10; anchors.rightMargin: 10
        verticalAlignment: TextInput.AlignVCenter
        text: f.text
        color: Theme.text
        font.family: f.mono ? Config.s.monoFont : Config.s.font
        font.pixelSize: 13
        clip: true
        selectByMouse: true
        onEditingFinished: if (text !== f.text) f.edited(text)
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
        Txt { anchors.verticalCenter: parent.verticalCenter; visible: !input.text && !input.activeFocus; text: f.placeholder; color: Theme.subtext }
    }
}
