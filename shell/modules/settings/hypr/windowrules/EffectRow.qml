pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "../../controls"
import "catalog.js" as Catalog
import "rules.js" as Rules

// One effect of a rule, with the control that fits its type: narrow controls sit on the right, wide ones
// (opacity, events, colours, fullscreen state) get their own line under the label. Used by RuleEditor.qml.
// Adapted from HyprMod (GPL-3.0).
ColumnLayout {
    id: er
    required property string modelData
    required property var value
    required property var monitors       // [{ name, description }] of the connected monitors
    signal edited(var value)
    signal removed()
    readonly property var spec: Catalog.effectSpec(modelData)
    readonly property string type: spec?.type ?? "custom"
    readonly property bool wide: ["opacity", "events", "gradient", "fsstate"].includes(type)
    Layout.fillWidth: true
    spacing: 0

    SRow {
        label: er.spec?.label ?? er.modelData
        sub: er.spec?.desc ?? "Written as-is: true/false and plain numbers as such, [..] / {..} as JSON, anything else as text."
        Row {
            spacing: 8
            Loader {
                anchors.verticalCenter: parent.verticalCenter
                sourceComponent: {
                    switch (er.type) {
                    case "bool": return eBoolC;
                    case "slider": return eSliderC;
                    case "int": return eIntC;
                    case "text": return eTextC;
                    case "choice": return eChoiceC;
                    case "pair": return ePairC;
                    case "ws": return eWsC;
                    case "mon": return eMonC;
                    case "custom": return eCustomC;
                    default: return null;
                    }
                }
            }
            IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "delete"; size: 30; iconSize: 17; onClicked: er.removed() }
        }
    }
    Loader {
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 14
        Layout.bottomMargin: 12
        active: er.wide
        visible: active
        sourceComponent: {
            switch (er.type) {
            case "opacity": return eOpacityC;
            case "events": return eEventsC;
            case "gradient": return eGradC;
            case "fsstate": return eFsC;
            default: return null;
            }
        }
    }

    Component {
        id: eBoolC
        SSwitch { on: Rules.truthy(er.value); onToggled: er.edited(!on) }
    }
    Component {
        id: eSliderC
        SSlider {
            width: 220
            from: er.spec.min
            to: er.spec.max
            step: er.spec.step
            unit: er.spec.unit ?? ""
            value: Number(er.value) || 0
            onMoved: x => er.edited(er.spec.int ? Math.round(x) : x)
        }
    }
    Component {
        id: eIntC
        Row {
            spacing: 6
            LiveField {
                width: 100
                text: Rules.showValue(er.value)
                onEdited: t => {
                    const n = parseInt(t);
                    er.edited(isNaN(n) ? "" : n);
                }
            }
            Txt { anchors.verticalCenter: parent.verticalCenter; text: er.spec.unit ?? ""; color: Theme.subtext }
        }
    }
    Component {
        id: eTextC
        LiveField { width: 200; text: Rules.showValue(er.value); placeholder: er.spec.ph ?? ""; onEdited: t => er.edited(t) }
    }
    Component {
        id: eChoiceC
        Dropdown {
            width: 170
            options: er.spec.choices.map(c => ({ value: c, label: c }))
            current: String(er.value ?? "")
            onPicked: x => er.edited(x)
        }
    }
    Component {
        id: ePairC
        Row {
            id: pc
            readonly property var p: Rules.pairOf(er.value)
            spacing: 6
            LiveField { width: 92; mono: true; text: pc.p[0]; placeholder: er.spec.ph?.[0] ?? ""; onEdited: t => er.edited(Rules.pairSet(er.value, 0, t)) }
            Txt { anchors.verticalCenter: parent.verticalCenter; text: er.spec.sep ?? "×"; color: Theme.subtext }
            LiveField { width: 92; mono: true; text: pc.p[1]; placeholder: er.spec.ph?.[1] ?? ""; onEdited: t => er.edited(Rules.pairSet(er.value, 1, t)) }
        }
    }
    Component {
        id: eWsC
        Row {
            id: wc
            readonly property string raw: String(er.value ?? "")
            readonly property bool silent: /\ssilent$/.test(raw)
            readonly property string base: raw.replace(/\s+silent$/, "")
            spacing: 8
            LiveField {
                width: 120
                text: wc.base
                placeholder: "1"
                onEdited: t => er.edited((wc.silent && t.trim()) ? t + " silent" : t)
            }
            Txt { anchors.verticalCenter: parent.verticalCenter; text: "Silent"; color: Theme.subtext }
            SSwitch {
                anchors.verticalCenter: parent.verticalCenter
                enabled: wc.base.trim() !== ""
                opacity: enabled ? 1 : 0.4
                on: wc.silent
                onToggled: er.edited(wc.silent ? wc.base : wc.base + " silent")
            }
        }
    }
    Component {
        id: eMonC
        Row {
            id: mc
            readonly property string raw: String(er.value ?? "")
            readonly property bool silent: /\ssilent$/.test(raw)
            readonly property string base: raw.replace(/\s+silent$/, "")
            spacing: 8
            Dropdown {
                width: 190
                placeholder: "Monitor"
                options: Rules.monitorOptions(er.monitors, mc.base)
                current: mc.base
                onPicked: x => er.edited(x + (mc.silent ? " silent" : ""))
            }
            Txt { anchors.verticalCenter: parent.verticalCenter; text: "Silent"; color: Theme.subtext }
            SSwitch {
                anchors.verticalCenter: parent.verticalCenter
                enabled: mc.base !== ""
                opacity: enabled ? 1 : 0.4
                on: mc.silent
                onToggled: er.edited(mc.silent ? mc.base : mc.base + " silent")
            }
        }
    }
    Component {
        id: eCustomC
        LiveField { width: 220; mono: true; text: Rules.showValue(er.value); onEdited: t => er.edited(Rules.parseValue(t)) }
    }
    Component {
        id: eOpacityC
        OpacityEditor { value: er.value; onEdited: t => er.edited(t) }
    }
    Component {
        id: eEventsC
        Flow {
            spacing: 6
            Repeater {
                model: Catalog.eventNames
                SButton {
                    required property string modelData
                    text: modelData
                    primary: Rules.hasEvent(er.value, modelData)
                    onClicked: er.edited(Rules.toggleEvent(er.value, modelData))
                }
            }
        }
    }
    Component {
        id: eGradC
        GradientEdit { value: Rules.gradText(er.value); onEdited: t => er.edited(Rules.gradValue(t)) }
    }
    Component {
        id: eFsC
        Flow {
            id: fc
            readonly property var p: Rules.fsPair(er.value)
            spacing: 10
            Row {
                spacing: 8
                Txt { anchors.verticalCenter: parent.verticalCenter; text: "Internal"; color: Theme.subtext }
                Dropdown { width: 200; options: Catalog.fsOptions; current: fc.p[0]; onPicked: x => er.edited(x + " " + fc.p[1]) }
            }
            Row {
                spacing: 8
                Txt { anchors.verticalCenter: parent.verticalCenter; text: "Client"; color: Theme.subtext }
                Dropdown { width: 200; options: Catalog.fsOptions; current: fc.p[1]; onPicked: x => er.edited(fc.p[0] + " " + x) }
            }
        }
    }
}
