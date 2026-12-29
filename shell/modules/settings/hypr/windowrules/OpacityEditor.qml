import QtQuick
import QtQuick.Layouts
import qs.components
import qs.components.settings
import "rules.js" as Rules

// Editor of the opacity effect: active, inactive and fullscreen values and the override switch.
// Used by EffectRow.qml.
// Adapted from HyprMod (GPL-3.0).
ColumnLayout {
    id: oc
    required property var value
    signal edited(string text)
    readonly property var p: Rules.parseOpacity(value)
    function put(vals, ov) {
        oc.edited(Rules.formatOpacity(vals, ov));
    }
    spacing: 4
    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Txt { text: "Active"; Layout.preferredWidth: 90 }
        Item { Layout.preferredWidth: 46; Layout.preferredHeight: 26 }
        SSlider {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            from: 0; to: 1; step: 0.05
            value: oc.p.vals[0]
            onMoved: x => {
                const a = oc.p.vals.slice();
                a[0] = x;
                oc.put(a, oc.p.override);
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Txt { text: "Inactive"; Layout.preferredWidth: 90 }
        SSwitch {
            Layout.preferredWidth: 46
            Layout.preferredHeight: 26
            on: oc.p.vals.length > 1
            onToggled: {
                const a = oc.p.vals.slice();
                if (a.length > 1)
                    a.length = 1;
                else
                    a.push(a[0]);
                oc.put(a, oc.p.override);
            }
        }
        SSlider {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            enabled: oc.p.vals.length > 1
            opacity: enabled ? 1 : 0.4
            from: 0; to: 1; step: 0.05
            value: oc.p.vals[1] ?? oc.p.vals[0]
            onMoved: x => {
                const a = oc.p.vals.slice();
                a[1] = x;
                oc.put(a, oc.p.override);
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Txt { text: "Fullscreen"; Layout.preferredWidth: 90 }
        SSwitch {
            Layout.preferredWidth: 46
            Layout.preferredHeight: 26
            enabled: oc.p.vals.length > 1
            opacity: enabled ? 1 : 0.4
            on: oc.p.vals.length > 2
            onToggled: {
                const a = oc.p.vals.slice();
                if (a.length > 2)
                    a.length = 2;
                else
                    a.push(a[0]);
                oc.put(a, oc.p.override);
            }
        }
        SSlider {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            enabled: oc.p.vals.length > 2
            opacity: enabled ? 1 : 0.4
            from: 0; to: 1; step: 0.05
            value: oc.p.vals[2] ?? oc.p.vals[0]
            onMoved: x => {
                const a = oc.p.vals.slice();
                a[2] = x;
                oc.put(a, oc.p.override);
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Txt { text: "Absolute (override)"; Layout.fillWidth: true }
        SSwitch {
            Layout.preferredWidth: 46
            Layout.preferredHeight: 26
            on: oc.p.override
            onToggled: oc.put(oc.p.vals, !oc.p.override)
        }
    }
}
