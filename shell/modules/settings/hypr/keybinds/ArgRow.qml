// One argument of the chosen action in the shortcut editor (BindEditor.qml): a switch, choice, number,
// text or table field. Takes the whole page: it reads the draft and calls the page's draft functions.
// Adapted from HyprMod (GPL-3.0).
pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components
import qs.components.settings
import "binds.js" as Binds

SRow {
    id: ar
    required property var page                  // KeybindsPage
    required property string modelData          // the argument's name
    // string arguments shown in a monospace field
    readonly property var monoArgs: ["cmd", "message", "prop", "value", "window", "target", "mods", "key"]
    readonly property var a: ar.page.argDef(ar.modelData)
    readonly property var val: ar.page.draft.vals[ar.modelData]
    readonly property int pairCount: Array.isArray(ar.val) ? ar.val.length : 0
    label: ar.a?.label ?? ar.modelData
    sub: ar.a?.hint ?? ""
    Loader {
        sourceComponent: {
            switch (ar.a?.type) {
            case "bool": return boolC;
            case "choice": return (ar.a.choices?.length ?? 0) <= 4 ? segC : listC;
            case "int": return intC;
            case "table": return tableC;
            default: return strC;
            }
        }
    }
    Component {
        id: boolC
        SSwitch {
            on: ar.val === true
            onToggled: ar.page.setVal(ar.modelData, ar.val !== true)
        }
    }
    Component {
        id: segC
        Segmented {
            small: true
            options: (ar.a?.choices ?? []).map(c => ({ label: c.label, value: c.value }))
            current: ar.val
            onPicked: v => ar.page.setVal(ar.modelData, v)
        }
    }
    Component {
        id: listC
        Dropdown {
            width: 220
            options: (ar.a?.choices ?? []).map(c => ({ label: c.label, value: c.value }))
            current: ar.val
            onPicked: v => ar.page.setVal(ar.modelData, v)
        }
    }
    Component {
        id: intC
        LiveField {
            width: 100
            mono: true
            placeholder: ar.a?.optional ? "optional" : "0"
            bad: String(ar.val ?? "").trim() !== "" && !/^-?\d+$/.test(String(ar.val).trim())
            text: String(ar.val ?? "")
            onEdited: t => ar.page.setVal(ar.modelData, t)
        }
    }
    Component {
        id: strC
        Column {
            spacing: 6
            LiveField {
                width: 240
                mono: ar.monoArgs.includes(ar.modelData)
                placeholder: ar.a?.placeholder ?? (ar.a?.optional ? "optional" : "")
                text: String(ar.val ?? "")
                onEdited: t => ar.page.setVal(ar.modelData, t)
            }
            Dropdown {
                readonly property var opts: ar.page.pickOptions(ar.a)
                visible: opts.length > 0
                width: 240
                options: opts
                current: String(ar.val ?? "")
                placeholder: Binds.pickPlaceholder(ar.a)
                onPicked: v => ar.page.setVal(ar.modelData, String(v))
            }
        }
    }
    Component {
        id: tableC
        Column {
            spacing: 6
            Repeater {
                model: ar.pairCount
                Row {
                    id: pr
                    required property int index
                    spacing: 6
                    LiveField {
                        width: 120
                        mono: true
                        placeholder: "float"
                        text: String(ar.page.pairAt(ar.modelData, pr.index).k ?? "")
                        onEdited: t => ar.page.setPair(ar.modelData, pr.index, "k", t)
                    }
                    LiveField {
                        width: 100
                        mono: true
                        placeholder: "true"
                        text: String(ar.page.pairAt(ar.modelData, pr.index).v ?? "")
                        onEdited: t => ar.page.setPair(ar.modelData, pr.index, "v", t)
                    }
                    RowAction {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: "close"
                        onClicked: ar.page.removePair(ar.modelData, pr.index)
                    }
                }
            }
            SButton {
                icon: "add"
                text: "Add rule"
                onClicked: ar.page.addPair(ar.modelData)
            }
        }
    }
}
