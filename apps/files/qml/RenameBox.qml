import QtQuick

// The little text box shown over a name while renaming (F2). Enter or clicking away keeps the new name, Esc cancels.
// For files only the part before the extension is selected first, like Windows.
Rectangle {
    id: root
    property string initial
    property bool isDir: false
    property bool multiline: false
    signal committed(string text)
    signal canceled

    color: Theme.field
    border.color: Theme.accent
    border.width: 1
    radius: 4
    implicitHeight: input.contentHeight + 6
    property bool done: false

    TextInput {
        SoftType {}
        id: input
        anchors.fill: parent
        anchors.margins: 3
        text: root.initial
        color: Theme.text
        selectionColor: Theme.selectionLine
        font.family: Theme.font
        font.pixelSize: 12
        wrapMode: root.multiline ? TextInput.WrapAnywhere : TextInput.NoWrap
        horizontalAlignment: root.multiline ? TextInput.AlignHCenter : TextInput.AlignLeft
        verticalAlignment: TextInput.AlignVCenter
        selectByMouse: true
        clip: true
        Keys.onEscapePressed: { root.done = true; root.canceled() }
        Keys.onReturnPressed: root.finish()
        Keys.onEnterPressed: root.finish()
        onActiveFocusChanged: if (!activeFocus && !root.done) root.finish()
        Component.onCompleted: {
            forceActiveFocus()
            const dot = root.initial.lastIndexOf(".")
            if (!root.isDir && dot > 0)
                select(0, dot)
            else
                selectAll()
        }
    }
    function finish() {
        if (done)
            return
        done = true
        committed(input.text)
    }
}
