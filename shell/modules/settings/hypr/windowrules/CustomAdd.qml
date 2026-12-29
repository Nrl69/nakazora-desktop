import QtQuick
import QtQuick.Layouts
import qs.components
import qs.components.settings
import "rules.js" as Rules

// Key and value entry for a condition or effect that is not in the catalog. Used by RuleEditor.qml.
// Adapted from HyprMod (GPL-3.0).
RowLayout {
    id: ca
    property var taken: []
    property bool closable: false
    property string keyHint: "key"
    property string keyText: ""
    property string valText: ""
    readonly property string cleanKey: keyText.trim()
    readonly property bool ok: cleanKey !== "" && !taken.includes(cleanKey)
    signal added(string key, var value)
    signal dismissed()
    Layout.fillWidth: true
    Layout.leftMargin: 14
    Layout.rightMargin: 14
    Layout.topMargin: 4
    Layout.bottomMargin: 10
    spacing: 8
    LiveField { Layout.preferredWidth: 170; mono: true; placeholder: ca.keyHint; text: ca.keyText; onEdited: t => ca.keyText = t }
    LiveField { Layout.fillWidth: true; mono: true; placeholder: "value: true, 0.8, text…"; text: ca.valText; onEdited: t => ca.valText = t }
    SButton {
        icon: "add"
        text: "Add"
        enabled: ca.ok
        onClicked: {
            ca.added(ca.cleanKey, Rules.parseValue(ca.valText));
            ca.keyText = "";
            ca.valText = "";
        }
    }
    IconButton { visible: ca.closable; icon: "close"; size: 32; iconSize: 17; onClicked: ca.dismissed() }
}
