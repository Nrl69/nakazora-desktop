import QtQuick
import qs.components.settings
import qs.services

// a row with a slider for the setting `key`
SettingRow {
    id: r
    property string key
    property real from
    property real to
    property string unit
    property real step: to - from <= 3 ? 0.01 : 1
    property real shown: 1
    SSlider {
        value: Draft.s[r.key]
        from: r.from
        to: r.to
        step: r.step
        unit: r.unit
        shown: r.shown
        onMoved: v => Draft.s[r.key] = v
    }
}
