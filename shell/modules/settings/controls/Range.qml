import QtQuick
import qs
import qs.components
import qs.services

SettingRow {
    id: r
    property string key
    property real from
    property real to
    property string unit
    property real scaleShown: 1
    implicitHeight: 64
    opacity: enabled ? 1 : 0.45
    Txt { x: 14; y: 10; text: r.label }
    Txt { anchors.right: parent.right; anchors.rightMargin: 14; y: 10; text: Math.round(Config.s[r.key] * r.scaleShown) + " " + r.unit; color: Theme.subtext }
    ValueBar {
        x: 14; y: 40; width: parent.width - 28
        frac: (Config.s[r.key] - r.from) / (r.to - r.from)
        onChangedTo: f => {
            const v = r.from + f * (r.to - r.from);
            Config.s[r.key] = r.to - r.from <= 3 ? Math.round(v * 100) / 100 : Math.round(v);
        }
    }
}
