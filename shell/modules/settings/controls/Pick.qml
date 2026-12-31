import QtQuick
import qs
import qs.components

// a row with a list to choose from for the setting `key`
SettingRow {
    id: p
    property string key
    property var options
    property var current: Config.s[key]
    property string placeholder: "Choose…"
    property int wide: 170
    signal picked(var value)
    onPicked: value => { if (key) Config.s[key] = value; }
    Dropdown {
        width: p.wide
        options: p.options
        current: p.current
        placeholder: p.placeholder
        onPicked: v => p.picked(v)
    }
}
