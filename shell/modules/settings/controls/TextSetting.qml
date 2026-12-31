import QtQuick
import qs
import qs.components.settings

// a row with a text field for the setting `key`
SettingRow {
    id: ts
    property string key
    property string placeholder
    SField { width: 210; text: Config.s[ts.key]; placeholder: ts.placeholder; onEdited: t => Config.s[ts.key] = t }
}
