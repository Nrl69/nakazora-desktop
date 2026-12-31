import QtQuick
import qs.components
import qs.services

// a row with a few choices side by side for the setting `key`
SettingRow {
    id: c
    property string key
    property var options
    property var current: Draft.s[key]
    signal picked(var value)
    onPicked: value => { if (key) Draft.s[key] = value; }
    // the choices are searchable too ("notch" finds Top bar)
    keywords: (c.options ?? []).map(o => o.label).join(" ")
    Segmented {
        small: true
        options: c.options
        current: c.current
        onPicked: v => c.picked(v)
    }
}
