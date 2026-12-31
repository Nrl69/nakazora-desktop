import QtQuick
import qs.components.settings
import qs.services

// a row with a text field for the setting `key`
SettingRow {
    id: ts
    property string key
    property string placeholder
    SField {
        id: field
        width: 210
        text: Draft.s[ts.key]
        placeholder: ts.placeholder
        savesOnLeave: true
        onEdited: t => Draft.s[ts.key] = t
    }
    // another page or closing the window: the field goes without losing the focus first
    Component.onDestruction: field.commit()
}
