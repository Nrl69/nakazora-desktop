import QtQuick
import qs
import qs.components

// a row with a few choices side by side for the setting `key`
SettingRow {
    id: c
    property string key
    property var options
    property var current: Config.s[key]
    signal picked(var value)
    onPicked: value => { if (key) Config.s[key] = value; }
    // the choices are searchable too ("notch" finds Top bar)
    keywords: (c.options ?? []).map(o => o.label).join(" ")
    Segmented {
        small: true
        options: c.options
        current: c.current
        onPicked: v => c.picked(v)
    }
}
