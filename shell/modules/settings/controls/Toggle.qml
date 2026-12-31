import QtQuick
import qs.components.settings
import qs.services

// a row with a switch for the setting `key`
SettingRow {
    id: t
    property string key
    SSwitch { on: Draft.s[t.key]; onToggled: Draft.s[t.key] = !Draft.s[t.key] }
}
