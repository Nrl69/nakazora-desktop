// The "press the keys" box of the shortcut editor (BindEditor.qml) with its Record button.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "combo.js" as Combo

RowLayout {
    id: recorder
    Layout.fillWidth: true
    Layout.leftMargin: 10
    Layout.rightMargin: 10
    Layout.topMargin: 4
    Layout.bottomMargin: 4
    spacing: 8

    required property string keysText     // the combination as it stands
    required property bool keysOk
    required property bool useUsTable     // name keys by their US position instead of by what Qt reports

    readonly property alias recording: catcher.recording

    signal started()
    // code: nativeScanCode (xkb keycode) of a recorded keyboard key, else 0
    signal recorded(string combo, bool release, int code)

    function stopRec() {
        catcher.cancel();
    }

    Rectangle {
        id: capPill
        Layout.fillWidth: true
        implicitHeight: 62
        radius: SLook.radius
        color: recorder.recording ? Qt.alpha(Theme.primary, 0.14) : SLook.field
        border.width: recorder.recording ? 1 : 0
        border.color: Theme.primary
        Behavior on color { CAnim {} }
        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Txt {
                width: parent.width
                text: recorder.recording ? (catcher.preview ? catcher.preview + " + …" : "Press the keys…")
                                                 : (recorder.keysText.trim() ? Combo.capText(recorder.keysText) : "Not set")
                font.family: Config.s.monoFont
                font.pixelSize: 16
                font.weight: Font.DemiBold
                color: recorder.recording || recorder.keysOk ? Theme.text : Theme.subtext
            }
            Txt {
                width: parent.width
                text: recorder.recording ? "Esc cancels · or click a mouse button / scroll here"
                    : recorder.keysOk ? "Click Record (or here) to record a new one"
                    : recorder.keysText.trim() ? "Not a valid shortcut: it needs exactly one key besides the modifiers"
                    : "Click Record, then press the keys"
                font.pixelSize: 11
                color: Theme.subtext
            }
        }
        KeyCatcher {
            id: catcher
            anchors.fill: parent
            useUsTable: recorder.useUsTable
            onRecordingChanged: if (recording) recorder.started()
            onRecorded: (combo, release, code) => recorder.recorded(combo, release, code)
        }
    }
    SButton {
        text: recorder.recording ? "Cancel" : "Record"
        icon: recorder.recording ? "close" : "radio_button_checked"
        primary: !recorder.recording
        onClicked: {
            if (recorder.recording)
                catcher.cancel();
            else
                catcher.start();
        }
    }
}
