import QtQuick
import qs
import qs.components.settings

// a row with a text field for the setting `key`
SettingRow {
    id: ts
    property string key
    property string placeholder
    SField {
        id: field
        width: 210
        text: Config.s[ts.key]
        placeholder: ts.placeholder
        savesOnLeave: true
        onEdited: t => Config.s[ts.key] = t
    }
    // another page or closing the window: the field goes without losing the focus first
    Component.onDestruction: field.commit()
}
