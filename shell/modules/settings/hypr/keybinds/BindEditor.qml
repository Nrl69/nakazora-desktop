// The "Add shortcut" / "Edit shortcut" dialog of the Keybinds page (../KeybindsPage.qml). Takes the whole
// page: the draft being edited and every function that changes or saves it stay there.
// Adapted from HyprMod (GPL-3.0).
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.components
import qs.components.settings
import qs.services
import "combo.js" as Combo

SDialog {
    id: dlg

    required property var page                  // KeybindsPage
    readonly property alias recorder: keyRecorder
    readonly property bool showCodeOption: !keyRecorder.recording && dlg.page.lastCode > 0 && dlg.page.keysOk && !/^(code:|mouse)/i.test(dlg.page.draftParsed.key)

    title: dlg.page.editIndex >= 0 || dlg.page.overrideOf !== "" ? "Edit shortcut" : "Add shortcut"
    acceptText: "Save"
    canAccept: dlg.page.canSave
    onAccepted: {
        keyRecorder.stopRec();
        dlg.page.commit();
    }
    onRejected: keyRecorder.stopRec()

    // shortcut
    SGroup {
        title: "Shortcut"
        KeyRecorder {
            id: keyRecorder
            keysText: String(dlg.page.draft.keys ?? "")
            keysOk: dlg.page.keysOk
            useUsTable: dlg.page.useUsTable
            onStarted: dlg.page.lastCode = 0
            onRecorded: (combo, release, code) => dlg.page.applyRecorded(combo, release, code)
        }
        Note {
            visible: dlg.page.grabOff
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            text: "Recording can't block existing shortcuts (binds:disable_keybind_grabbing is on); type the keys instead."
        }
        RowLayout {
            visible: dlg.showCodeOption
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            spacing: 8
            Txt {
                Layout.fillWidth: true
                text: "Key code " + dlg.page.lastCode
                font.pixelSize: 12
                color: Theme.subtext
            }
            SButton {
                text: "Bind by key code"
                onClicked: dlg.page.useKeyCode()
            }
        }
        SRow {
            label: "Keys"
            sub: "Or type them, e.g. SUPER + SHIFT + Q"
            LiveField {
                width: 240
                mono: true
                placeholder: "SUPER + SHIFT + Q"
                bad: String(dlg.page.draft.keys ?? "").trim() !== "" && !dlg.page.keysOk
                text: String(dlg.page.draft.keys ?? "")
                onEdited: t => dlg.page.setKeysText(t)
            }
        }
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 4
            spacing: 6
            Repeater {
                model: Combo.modOrder
                Chip {
                    id: mc
                    required property var modelData
                    text: mc.modelData.name
                    on: (dlg.page.draftParsed.mask & mc.modelData.bit) !== 0
                    onClicked: dlg.page.toggleMod(mc.modelData.bit)
                }
            }
        }
        SRow {
            label: "Special key"
            sub: "Mouse buttons, the scroll wheel and media keys"
            Dropdown {
                width: 240
                options: Combo.specialKeys
                current: dlg.page.draftParsed.key
                placeholder: "Choose a key"
                onPicked: v => dlg.page.setKeyPart(v)
            }
        }
        ColumnLayout {
            visible: dlg.page.conflictLines.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 6
            spacing: 2
            Txt {
                text: "Also used by:"
                font.pixelSize: 12
                font.weight: Font.DemiBold
                color: Theme.error
            }
            Repeater {
                model: dlg.page.conflictLines
                Txt {
                    id: cl
                    required property string modelData
                    Layout.fillWidth: true
                    text: cl.modelData
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                }
            }
            Txt {
                Layout.fillWidth: true
                text: "Hyprland runs all of them."
                font.pixelSize: 12
                color: Theme.subtext
            }
        }
        SRow {
            visible: dlg.page.exConflicts.length > 0
            label: dlg.page.exConflicts.length > 1 ? "Turn off the other ones" : "Turn off the other one"
            sub: "Switches off the shortcut from the config, like editing it would"
            SSwitch {
                on: dlg.page.draft.turnOff === true
                onToggled: dlg.page.setDraft("turnOff", dlg.page.draft.turnOff !== true)
            }
        }
    }

    // action
    SGroup {
        title: "Action"
        Hint {
            visible: dlg.page.editorNote !== "" && !dlg.page.draftEntry && !dlg.page.draft.custom
            text: dlg.page.editorNote
        }
        SRow {
            visible: !!dlg.page.draft.custom
            label: "Custom action"
            sub: "Not in the list, so it is kept exactly as it is: " + (dlg.page.draft.custom ? HyprConf.dsp(dlg.page.draft.custom.name, dlg.page.draft.custom.args ?? []) : "")
            SButton {
                text: "Choose another action"
                onClicked: dlg.page.clearCustom()
            }
        }
        SRow {
            visible: !dlg.page.draft.custom
            label: "Category"
            Dropdown {
                width: 260
                options: dlg.page.groupOptions
                current: dlg.page.pickGroup
                onPicked: v => dlg.page.pickGroup = v
            }
        }
        SRow {
            visible: !dlg.page.draft.custom
            label: "Action"
            Dropdown {
                width: 260
                options: dlg.page.actionOptions
                current: dlg.page.draftEntryId
                placeholder: "Choose an action"
                onPicked: v => dlg.page.chooseEntry(v)
            }
        }
        Hint {
            visible: !!dlg.page.draftEntry && !dlg.page.draft.custom && String(dlg.page.draftEntry?.description ?? "") !== ""
            text: dlg.page.draftEntry?.description ?? ""
        }
        Note {
            visible: !!dlg.page.draftEntry?.caution && !dlg.page.draft.custom
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            text: dlg.page.draftEntry?.caution ?? ""
        }
        Note {
            visible: dlg.page.mouseHint && !dlg.page.draft.custom
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            text: "Use a mouse button key, e.g. SUPER + mouse:272"
        }
        Hint {
            visible: !!dlg.page.draftEntry?.mouse && !dlg.page.draft.custom && dlg.page.draft.flags?.mouse !== true
            text: "Hyprland's own examples add mouse = true to drag binds. That flag isn't in the 0.56.2 API stubs, so it isn't added here."
        }
        Repeater {
            model: dlg.page.argNames
            ArgRow {
                page: dlg.page
            }
        }
        SRow {
            visible: dlg.page.hasAdvancedArgs && !dlg.page.draft.custom
            label: "More options"
            sub: "Rarely needed fields of this action"
            SSwitch {
                on: dlg.page.argsMore
                onToggled: dlg.page.argsMore = !dlg.page.argsMore
            }
        }
    }

    // flags
    SGroup {
        title: "Options"
        FlagRow { flag: "repeating"; label: "Repeat while held"; sub: "Repeats while the keys are held down" }
        FlagRow { flag: "locked"; label: "Works on the lock screen"; sub: "Also works while an input inhibitor (e.g. a lock screen) is active" }
        FlagRow { flag: "release"; label: "Run on key release"; sub: "Triggers when the key is released" }
        FlagRow { flag: "non_consuming"; label: "Also send the key to the app"; sub: "The focused window gets the key too" }
        FlagRow { flag: "mouse"; label: "Mouse drag"; sub: "Hold the keys and drag with the mouse (for Move / Resize window with a mouse button)" }
        SRow {
            label: "Description"
            sub: "Shown in hyprctl binds"
            LiveField {
                width: 240
                placeholder: "optional"
                text: String(dlg.page.draft.flags?.description ?? "")
                onEdited: t => dlg.page.setFlag("description", t === "" ? undefined : t)
            }
        }
        SRow {
            label: "More options"
            sub: "Long press, click/drag, devices and more"
            SSwitch {
                on: dlg.page.flagsMore
                onToggled: dlg.page.flagsMore = !dlg.page.flagsMore
            }
        }
        FlagRow { visible: dlg.page.flagsMore; flag: "long_press"; label: "Run on long press"; sub: "Triggers on a long press of the key" }
        FlagRow { visible: dlg.page.flagsMore; flag: "click"; label: "Click only"; sub: "Triggers on release while the cursor stays within binds:drag_threshold" }
        FlagRow { visible: dlg.page.flagsMore; flag: "drag"; label: "Drag only"; sub: "Triggers on release when the cursor moved past binds:drag_threshold" }
        FlagRow { visible: dlg.page.flagsMore; flag: "transparent"; label: "Can't be shadowed by other binds"; sub: "Other binds can't hide this one" }
        FlagRow { visible: dlg.page.flagsMore; flag: "ignore_mods"; label: "Ignore modifiers"; sub: "Triggers whatever modifiers are held" }
        FlagRow { visible: dlg.page.flagsMore; flag: "dont_inhibit"; label: "Works even when an app blocks shortcuts"; sub: "Bypasses an app's request to inhibit keybinds" }
        FlagRow { visible: dlg.page.flagsMore; flag: "submap_universal"; label: "Works in every submap"; sub: "Active no matter which submap is on" }
        FlagRow { visible: dlg.page.flagsMore; flag: "allow_input_capture"; label: "Works during input capture"; sub: "Still runs while an app captures input" }
        SRow {
            visible: dlg.page.flagsMore
            label: "Only on devices"
            sub: dlg.page.devList.length ? "Pick more, or click a device below to remove it" : "Empty = every device (names from hyprctl devices)"
            Dropdown {
                width: 240
                options: dlg.page.queries.deviceNames.filter(n => !dlg.page.devList.includes(n)).map(n => ({ value: n, label: n }))
                placeholder: dlg.page.queries.deviceNames.length ? "Add a device" : "No devices found"
                onPicked: v => dlg.page.setDevices(dlg.page.devList.concat([v]), dlg.page.devInclusive)
            }
        }
        Flow {
            visible: dlg.page.flagsMore && dlg.page.devList.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 4
            spacing: 6
            Repeater {
                model: dlg.page.devList
                Chip {
                    id: dc
                    required property string modelData
                    text: dc.modelData
                    closable: true
                    onClicked: dlg.page.setDevices(dlg.page.devList.filter(n => n !== dc.modelData), dlg.page.devInclusive)
                }
            }
        }
        SRow {
            visible: dlg.page.flagsMore && dlg.page.devList.length > 0
            label: "All except these"
            sub: "On: every device but the ones above"
            SSwitch {
                on: !dlg.page.devInclusive
                onToggled: dlg.page.setDevices(dlg.page.devList, !dlg.page.devInclusive)
            }
        }
        ColumnLayout {
            visible: dlg.page.keptFlags.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 8
            spacing: 6
            Txt {
                Layout.fillWidth: true
                text: "Kept as they are (not settings of this page). Click one to remove it."
                font.pixelSize: 11
                color: Theme.subtext
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: dlg.page.keptFlags
                    Chip {
                        id: kc
                        required property string modelData
                        text: "Kept: " + kc.modelData
                        closable: true
                        onClicked: dlg.page.setFlag(kc.modelData, undefined)
                    }
                }
            }
        }
    }

    // preview
    SGroup {
        title: "Preview"
        TextEdit {
            SoftType {}
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.topMargin: 2
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
            text: dlg.page.draftLua
            color: dlg.page.canSave ? Theme.text : Theme.subtext
            selectionColor: Theme.primary
            selectedTextColor: Theme.primaryText
            font.family: Config.s.monoFont
            font.pixelSize: 12
        }
        Txt {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.topMargin: 6
            Layout.bottomMargin: 12
            text: "Save writes it to " + HyprConf.target.replace(Quickshell.env("HOME"), "~") + " and reloads Hyprland."
            font.pixelSize: 11
            color: Theme.subtext
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            elide: Text.ElideNone
        }
    }

    // on/off row for one HL.BindOptions boolean
    component FlagRow: SRow {
        id: fr
        property string flag
        SSwitch {
            on: dlg.page.draft.flags?.[fr.flag] === true
            onToggled: dlg.page.setFlag(fr.flag, dlg.page.draft.flags?.[fr.flag] === true ? undefined : true)
        }
    }

    // small pill: modifier toggles, chosen devices, kept flags
    component Chip: Rectangle {
        id: chip
        property string text
        property bool on: false
        property bool closable: false
        signal clicked()
        implicitWidth: chipRow.implicitWidth + 22
        implicitHeight: 28
        radius: 14
        color: chip.on ? Theme.primary : (chipArea.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0.6))
        Behavior on color { CAnim {} }
        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 4
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.text
                font.pixelSize: 12
                font.weight: Font.DemiBold
                color: chip.on ? Theme.primaryText : Theme.text
            }
            Icon {
                visible: chip.closable
                anchors.verticalCenter: parent.verticalCenter
                text: "close"
                size: 14
                color: chip.on ? Theme.primaryText : Theme.subtext
            }
        }
        MouseArea {
            id: chipArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }
}
