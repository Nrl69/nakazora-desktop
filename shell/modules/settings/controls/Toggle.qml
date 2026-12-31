import QtQuick
import qs
import qs.components.settings

// a row with a switch for the setting `key`
SettingRow {
    id: t
    property string key
    SSwitch { on: Config.s[t.key]; onToggled: Config.s[t.key] = !Config.s[t.key] }
}
