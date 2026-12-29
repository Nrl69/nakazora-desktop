import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// Footer of an effect group: an empty hint and the "add effect" dropdown. Used by RuleEditor.qml.
// Adapted from HyprMod (GPL-3.0).
ColumnLayout {
    id: ea
    required property var options        // [{ value, label }] of the effects not used yet
    property string placeholder
    property bool empty: false
    signal picked(var key)
    Layout.fillWidth: true
    Layout.leftMargin: 14
    Layout.rightMargin: 14
    Layout.topMargin: 4
    Layout.bottomMargin: 10
    spacing: 8
    Txt {
        visible: ea.empty
        Layout.fillWidth: true
        text: "None yet."
        color: Theme.subtext
        font.pixelSize: 12
    }
    Dropdown {
        visible: ea.options.length > 0
        Layout.preferredWidth: 240
        placeholder: ea.placeholder
        options: ea.options
        onPicked: v => ea.picked(v)
    }
}
