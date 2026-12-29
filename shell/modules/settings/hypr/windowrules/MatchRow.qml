pragma ComponentBehavior: Bound
import QtQuick
import qs.components
import qs.components.settings
import "catalog.js" as Catalog
import "rules.js" as Rules

// One condition of a rule's match table, with the control that fits its kind. Used by RuleEditor.qml.
// Adapted from HyprMod (GPL-3.0).
SRow {
    id: mr
    required property string modelData
    required property var value
    signal edited(var value)
    signal removed()
    readonly property var kind: Catalog.matchKind(modelData)
    readonly property bool neg: typeof value === "string" && value.startsWith("negative:")
    readonly property string body: typeof value === "string" ? (neg ? value.slice(9) : value) : ""
    label: kind?.label ?? modelData
    sub: kind?.desc ?? "Custom matcher. true/false and plain numbers are written as such, anything else as text."
    Row {
        spacing: 8
        Loader {
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: {
                switch (mr.kind?.kind) {
                case "regex": return mRegexC;
                case "text": return mTextC;
                case "bool": return mBoolC;
                case "choice": return mChoiceC;
                case "fsstate": return mFsC;
                default: return mCustomC;
                }
            }
        }
        IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "delete"; size: 30; iconSize: 17; onClicked: mr.removed() }
    }
    Component {
        id: mRegexC
        Row {
            spacing: 6
            SButton {
                anchors.verticalCenter: parent.verticalCenter
                text: "Not"
                primary: mr.neg
                onClicked: mr.edited((mr.neg ? "" : "negative:") + mr.body)
            }
            LiveField {
                width: 190
                mono: true
                text: mr.body
                placeholder: mr.kind?.ph ?? ""
                onEdited: t => mr.edited((mr.neg ? "negative:" : "") + t)
            }
        }
    }
    Component {
        id: mTextC
        LiveField { width: 190; text: Rules.showValue(mr.value); placeholder: mr.kind?.ph ?? ""; onEdited: t => mr.edited(t) }
    }
    Component {
        id: mBoolC
        SSwitch { on: Rules.truthy(mr.value); onToggled: mr.edited(!on) }
    }
    Component {
        id: mChoiceC
        Dropdown {
            width: 170
            options: (mr.kind?.choices ?? []).map(c => ({ value: c, label: c }))
            current: String(mr.value ?? "")
            onPicked: x => mr.edited(x)
        }
    }
    Component {
        id: mFsC
        Dropdown { width: 220; options: Catalog.fsOptions; current: Number(mr.value ?? 0); onPicked: x => mr.edited(x) }
    }
    Component {
        id: mCustomC
        LiveField { width: 190; mono: true; text: Rules.showValue(mr.value); onEdited: t => mr.edited(Rules.parseValue(t)) }
    }
}
