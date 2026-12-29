pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "catalog.js" as Catalog
import "rules.js" as Rules

// Dialog that edits one window rule: name, conditions, effects and a preview of the Lua line.
// Used by WindowRulesPage.qml. The draft is the page's state, so the whole page is passed in.
// Adapted from HyprMod (GPL-3.0).
SDialog {
    id: editor
    required property var page
    title: editor.page.editIndex >= 0 ? "Edit window rule" : "New window rule"
    acceptText: "Apply"
    canAccept: editor.page.hasCondition && editor.page.hasEffect
    onAccepted: editor.page.saveEditor()

    SGroup {
        title: "Rule"
        SRow {
            label: "Name"
            sub: "Optional. Written with the rule as its name."
            LiveField { width: 220; placeholder: "e.g. float-pavucontrol"; text: editor.page.draft.name ?? ""; onEdited: t => editor.page.setName(t) }
        }
        SRow {
            label: "Enabled"
            sub: "Off keeps the rule in the list but leaves it out of the config."
            SSwitch { on: editor.page.draft.enabled !== false; onToggled: editor.page.toggleDraftEnabled() }
        }
    }

    SGroup {
        title: "Match windows where… (all must apply)"
        Repeater {
            model: editor.page.matchKeys
            MatchRow {
                id: matchRow
                value: editor.page.draft.match?.[matchRow.modelData]
                onEdited: v => editor.page.setMatch(matchRow.modelData, v)
                onRemoved: editor.page.removeMatch(matchRow.modelData)
            }
        }
        CustomAdd {
            visible: editor.page.customMatchOpen
            closable: true
            taken: editor.page.matchKeys
            keyHint: "matcher key"
            onAdded: (k, v) => {
                editor.page.setMatch(k, v);
                editor.page.customMatchOpen = false;
            }
            onDismissed: editor.page.customMatchOpen = false
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.topMargin: 4
            Layout.bottomMargin: 10
            spacing: 8
            Dropdown {
                Layout.preferredWidth: 220
                placeholder: "Add condition…"
                options: editor.page.matchAddOptions
                onPicked: v => {
                    if (v === "__custom__")
                        editor.page.customMatchOpen = true;
                    else
                        editor.page.addMatch(v);
                }
            }
            Item { Layout.fillWidth: true }
            SButton { icon: "select_window"; text: "Pick from open window"; onClicked: editor.page.openPicker("editor") }
        }
        Txt {
            visible: !!editor.page.picked
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 10
            text: editor.page.picked ? "New conditions are filled from " + Rules.winTitle(editor.page.picked) + " (" + (editor.page.picked["class"] || "no class") + ")." : ""
            color: Theme.subtext
            font.pixelSize: 11
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
    }

    SGroup {
        title: "Static effects · applied once, when a window opens"
        Repeater {
            model: editor.page.staticKeys
            DraftEffect {}
        }
        EffectAdd {
            options: editor.page.addOptions("static")
            placeholder: "Add static effect…"
            empty: editor.page.staticKeys.length === 0
            onPicked: key => editor.page.addEffect(key)
        }
    }

    SGroup {
        title: "Dynamic effects · re-checked while the window is open"
        Repeater {
            model: editor.page.dynamicKeys
            DraftEffect {}
        }
        EffectAdd {
            options: editor.page.addOptions("dynamic")
            placeholder: "Add dynamic effect…"
            empty: editor.page.dynamicKeys.length === 0
            onPicked: key => editor.page.addEffect(key)
        }
    }

    SGroup {
        title: "Other effects · plugins or anything not listed"
        Repeater {
            model: editor.page.customKeys
            DraftEffect {}
        }
        CustomAdd {
            taken: Catalog.reserved.concat(Object.keys(editor.page.draft))
            keyHint: "effect key"
            onAdded: (k, v) => editor.page.setEffect(k, v)
        }
    }

    Txt {
        visible: !editor.page.hasCondition || !editor.page.hasEffect
        Layout.fillWidth: true
        Layout.leftMargin: 6
        text: !editor.page.hasCondition ? "Fill in at least one condition." : "Add at least one effect."
        color: Theme.error
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    SGroup {
        title: "Preview"
        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 12
            spacing: 6
            Txt {
                Layout.fillWidth: true
                text: editor.page.previewText
                font.family: Config.s.monoFont
                font.pixelSize: 12
                wrapMode: Text.WrapAnywhere
                elide: Text.ElideNone
            }
            Txt {
                visible: editor.page.draft.enabled === false
                Layout.fillWidth: true
                text: "Disabled: the rule is kept in the list but not written to the config."
                color: Theme.subtext
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
    }

    // an effect row wired to the draft
    component DraftEffect: EffectRow {
        id: fx
        value: editor.page.draft[fx.modelData]
        monitors: editor.page.monitors
        onEdited: v => editor.page.setEffect(fx.modelData, v)
        onRemoved: editor.page.removeEffect(fx.modelData)
    }
}
