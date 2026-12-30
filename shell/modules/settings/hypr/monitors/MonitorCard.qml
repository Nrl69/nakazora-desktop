pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "model.js" as Model
import "labels.js" as Labels

// The settings card of one monitor, one per connected output on MonitorsPage. It reads the drafts and
// calls the edit functions of the page, so it takes the whole page. Adapted from HyprMod (GPL-3.0).
SGroup {
    id: card
    required property var page
    required property int index
    readonly property var dr: card.page.drafts[index] ?? null
    readonly property var bs: card.page.base[index] ?? null
    readonly property var lv: dr ? Model.liveOf(card.page.live, dr.name) : null
    readonly property int si: lv ? Model.savedIndexFor(card.page.savedMons, lv) : -1
    readonly property var savedEntry: si >= 0 ? card.page.savedMons[si] : null
    readonly property bool on: !!dr && dr.enabled && !dr.removed
    readonly property bool cardChanged: Model.differs(card.page.drafts, card.page.base, card.index)
    readonly property var msize: Model.modeSize(dr, card.page.live)
    readonly property var lsize: Model.logical(dr, card.page.live)
    readonly property var validScales: Model.scalesFor(msize.w, msize.h)
    readonly property bool mirrored: !!dr && dr.mirror !== ""
    readonly property var mirroredBy: dr ? card.page.drafts.filter(o => o.enabled && o.mirror === card.dr.name).map(o => o.name) : []
    readonly property bool hdrOn: !!dr && (dr.cm === "hdr" || dr.cm === "hdredid")
    readonly property string descPfx: Model.descPrefix(lv)
    readonly property bool descClash: descPfx !== "" && card.page.live.some(m => m.name !== card.lv.name && String(m.description ?? "").startsWith(card.descPfx))
    readonly property bool shared: Model.sharesEntry(card.page.savedMons, lv, card.page.live)
    readonly property var extras: savedEntry ? Model.extraKeys.filter(k => card.savedEntry[k] !== undefined && card.savedEntry[k] !== null) : []
    readonly property bool lastOn: !!dr && dr.enabled && card.page.enabledCount <= 1
    readonly property var scaleSeg: {
        if (!dr) return 1;
        if (customScale || typeof dr.scale !== "number") return "custom";
        const p = Labels.scalePresets.find(v => Math.abs(v - card.dr.scale) < 1e-6);
        return p !== undefined ? p : "custom";
    }
    property bool more: false
    property bool customScale: false
    visible: !!dr

    Connections {
        target: card.page
        function onDiscarded(i: int): void {
            if (i < 0 || i === card.index)
                card.customScale = false;
        }
    }

    component Chip: Rectangle {
        id: chip
        property string text
        property bool accent: false
        implicitWidth: chipTxt.implicitWidth + 16
        implicitHeight: 22
        radius: 11
        color: accent ? Qt.alpha(Theme.primary, 0.18) : Theme.containerHigh
        Txt {
            id: chipTxt
            anchors.centerIn: parent
            text: chip.text
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: chip.accent ? Theme.primary : Theme.subtext
        }
    }

    // header: number, name, chips, discard, remove, on/off
    Item {
        Layout.fillWidth: true
        implicitHeight: hdr.implicitHeight + 20
        RowLayout {
            id: hdr
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            Rectangle {
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: card.on ? Theme.primary : Theme.containerHigh
                Txt {
                    anchors.centerIn: parent
                    text: String(card.index + 1)
                    font.weight: Font.DemiBold
                    color: card.on ? Theme.primaryText : Theme.subtext
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Txt {
                    Layout.fillWidth: true
                    text: card.lv ? Model.titleOf(card.lv) : (card.dr?.name ?? "")
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
                Txt {
                    Layout.fillWidth: true
                    text: Labels.liveLine(card.lv)
                    font.pixelSize: 11
                    color: Theme.subtext
                }
            }
            Chip { visible: card.si >= 0 && !(card.dr?.removed ?? false); text: "Saved" }
            Chip { visible: card.cardChanged; text: "Changed"; accent: true }
            IconButton {
                visible: card.cardChanged
                icon: "undo"; size: 30; iconSize: 18
                onClicked: card.page.discardCard(card.index)
            }
            IconButton {
                visible: card.si >= 0
                icon: card.dr?.removed ? "restore_from_trash" : "delete"
                size: 30; iconSize: 18
                fg: card.dr?.removed ? Theme.text : Theme.error
                onClicked: card.page.toggleRemoved(card.index)
            }
            SSwitch {
                implicitWidth: 46
                implicitHeight: 26
                on: card.dr?.enabled ?? false
                enabled: !(card.dr?.removed ?? false) && !card.lastOn
                opacity: enabled ? 1 : 0.4
                onToggled: card.page.toggleEnabled(card.index)
            }
        }
    }

    Note {
        visible: !!card.dr && card.dr.removed
        text: "This monitor's saved entry is dropped on Apply; Hyprland then uses the other monitor rules in the config for it."
    }
    Note {
        visible: !!card.dr && !card.dr.enabled && !card.dr.removed
        text: "Off: its windows and workspaces move to the remaining monitors. To only switch the screen off, use the dpms dispatcher."
    }
    Note {
        visible: card.lastOn && card.page.drafts.length > 1
        text: "This is the only monitor that is on, so it can't be turned off."
    }

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 0
        visible: !!card.dr && !card.dr.removed
        enabled: card.on

        SRow {
            label: "Resolution and refresh rate"
            sub: card.lv && card.lv.width > 0 ? "Now " + card.lv.width + " × " + card.lv.height + " · " + Model.fmtNum(card.lv.refreshRate) + " Hz" : "Not running now"
            changed: card.page.fieldChanged(card.index, ["mode"])
            onResetRequested: card.page.resetFields(card.index, ["mode"])
            Dropdown {
                width: 240
                options: Labels.modeOptions(card.dr, card.lv)
                current: card.dr?.mode ?? ""
                placeholder: "No modes reported"
                onPicked: v => card.page.setMode(card.index, v)
            }
        }
        SRow {
            label: "Scale"
            sub: "Logical size " + card.lsize.w + " × " + card.lsize.h + (card.page.notes[card.dr?.name ?? ""] ? " · " + card.page.notes[card.dr.name] : "")
            changed: card.page.fieldChanged(card.index, ["scale"])
            onResetRequested: {
                card.customScale = false;
                card.page.resetFields(card.index, ["scale"]);
            }
            Segmented {
                small: true
                options: Labels.scaleSegs
                current: card.scaleSeg
                onPicked: v => {
                    if (v === "custom") {
                        card.customScale = true;
                    } else {
                        card.customScale = false;
                        card.page.setScale(card.index, v);
                    }
                }
            }
        }
        SRow {
            visible: card.scaleSeg === "custom"
            Layout.leftMargin: 16
            label: "Custom scale"
            sub: card.validScales.length ? "Only scales that divide " + card.msize.w + " × " + card.msize.h + " into whole pixels" : "The mode's size is unknown, so scales can't be checked"
            Dropdown {
                width: 200
                options: Labels.scaleOptions(card.validScales, card.dr?.scale)
                current: card.dr?.scale
                onPicked: v => card.page.setScale(card.index, v)
            }
        }
        SRow {
            label: "Rotation"
            sub: "90° and 270° swap width and height"
            changed: card.page.fieldChanged(card.index, ["transform"])
            onResetRequested: card.page.resetFields(card.index, ["transform"])
            Dropdown {
                width: 200
                options: Labels.rotOptions
                current: card.dr?.transform ?? 0
                onPicked: v => card.page.setTransform(card.index, v)
            }
        }
        SRow {
            label: "Position"
            sub: card.mirrored ? "Not used while mirroring"
                               : (card.dr?.posKeyword ? "Automatic (" + card.dr.posKeyword + ") — type a value or drag to set an exact position"
                                                      : "Top-left corner in logical pixels (after scale and rotation); negative values are allowed")
            enabled: !card.mirrored
            changed: card.page.fieldChanged(card.index, ["x", "y", "posKeyword"])
            onResetRequested: card.page.resetFields(card.index, ["x", "y", "posKeyword"])
            Row {
                spacing: 6
                Txt { anchors.verticalCenter: parent.verticalCenter; text: "X"; color: Theme.subtext }
                SField {
                    width: 78
                    anchors.verticalCenter: parent.verticalCenter
                    mono: true
                    text: String(card.dr?.x ?? 0)
                    onEdited: t => card.page.setPos(card.index, "x", t)
                }
                Txt { anchors.verticalCenter: parent.verticalCenter; text: "Y"; color: Theme.subtext }
                SField {
                    width: 78
                    anchors.verticalCenter: parent.verticalCenter
                    mono: true
                    text: String(card.dr?.y ?? 0)
                    onEdited: t => card.page.setPos(card.index, "y", t)
                }
                SButton {
                    visible: !!card.dr && !card.dr.posKeyword && (card.dr.x !== 0 || card.dr.y !== 0) && card.page.drafts.length > 1
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Move to 0,0"
                    onClicked: card.page.makeOrigin(card.index)
                }
            }
        }

        // advanced (collapsed)
        Item {
            Layout.fillWidth: true
            implicitHeight: 46
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: card.more = !card.more
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 8
                Txt { text: "Advanced"; font.weight: Font.DemiBold }
                Txt {
                    Layout.fillWidth: true
                    visible: !card.more
                    text: Labels.advSummary(card.dr)
                    font.pixelSize: 11
                    color: Theme.subtext
                }
                Item { Layout.fillWidth: true; visible: card.more }
                Icon {
                    text: "expand_more"
                    size: 20
                    color: Theme.subtext
                    rotation: card.more ? 180 : 0
                    Behavior on rotation { Anim { spring: false; ms: 200 } }
                }
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            visible: card.more

            SRow {
                label: "Mirror"
                sub: card.mirroredBy.length && !card.mirrored ? "Mirrored by " + card.mirroredBy.join(", ") + ", so it can't mirror another monitor"
                                                              : "Show another monitor's picture. It is not re-rendered: a 1080p source stays 1080p on a 4K screen"
                enabled: card.mirroredBy.length === 0 || card.mirrored
                changed: card.page.fieldChanged(card.index, ["mirror"])
                onResetRequested: card.page.resetFields(card.index, ["mirror"])
                Dropdown {
                    width: 240
                    options: Labels.mirrorOptions(card.page.drafts, card.index, card.page.live)
                    current: card.dr?.mirror ?? ""
                    onPicked: v => card.page.setMirror(card.index, v)
                }
            }
            SRow {
                label: "Bit depth"
                sub: "Now " + (card.lv?.currentFormat || "unknown") + (String(card.lv?.currentFormat ?? "").includes("2101010") ? " (10-bit)" : "")
                     + ". 10-bit is recommended for colour management; some monitors only emulate it (8-bit + FRC)"
                changed: card.page.fieldChanged(card.index, ["bitdepth"])
                onResetRequested: card.page.resetFields(card.index, ["bitdepth"])
                Segmented {
                    small: true
                    options: [{ label: "8-bit", value: 8 }, { label: "10-bit", value: 10 }]
                    current: card.dr?.bitdepth === 10 ? 10 : 8
                    onPicked: v => card.page.setBitdepth(card.index, v)
                }
            }
            SRow {
                label: "Colour management"
                sub: "Now " + (card.lv?.colorManagementPreset || "unknown") + ". The HDR presets are experimental"
                changed: card.page.fieldChanged(card.index, ["cm"])
                onResetRequested: card.page.resetFields(card.index, ["cm"])
                Dropdown {
                    width: 240
                    options: Labels.cmChoices(card.dr?.cm)
                    current: card.dr?.cm ?? ""
                    onPicked: v => card.page.setField(card.index, "cm", String(v))
                }
            }
            Note {
                visible: !!card.dr && ["wide", "hdr", "hdredid"].includes(card.dr.cm) && card.dr.bitdepth !== 10
                bad: true
                text: "Wide colour gamut without 10-bit: Hyprland warns that the display is not in 10-bit mode. Set Bit depth to 10-bit."
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                visible: card.hdrOn
                Repeater {
                    model: Model.hdrSpecs
                    SRow {
                        id: hr
                        required property var modelData
                        readonly property var val: Model.hdrVal(card.dr, hr.modelData.k)
                        Layout.leftMargin: 16
                        label: hr.modelData.label
                        sub: hr.val === undefined ? "Not set (default " + hr.modelData.defText + ")" : hr.modelData.sub
                        changed: Model.canon(hr.val) !== Model.canon(Model.hdrVal(card.bs, hr.modelData.k))
                        onResetRequested: card.page.resetHdr(card.index, hr.modelData.k)
                        SSlider {
                            from: hr.modelData.from
                            to: hr.modelData.to
                            step: hr.modelData.step
                            value: hr.val !== undefined ? Number(hr.val) : hr.modelData.def
                            onMoved: v => card.page.setHdr(card.index, hr.modelData.k, hr.modelData.isInt ? Math.round(v) : v)
                        }
                    }
                }
                SRow {
                    Layout.leftMargin: 16
                    label: "Reset HDR values"
                    sub: "Remove these values so Hyprland's defaults apply"
                    SButton {
                        icon: "restart_alt"
                        text: "Reset"
                        enabled: Object.keys(card.dr?.hdr ?? {}).length > 0
                        onClicked: card.page.clearHdr(card.index)
                    }
                }
            }
            SRow {
                label: "Variable refresh rate"
                sub: "Overrides misc:vrr for this monitor"
                changed: card.page.fieldChanged(card.index, ["vrr"])
                onResetRequested: card.page.resetFields(card.index, ["vrr"])
                Dropdown {
                    width: 240
                    options: Labels.vrrOptions
                    current: card.dr?.vrr ?? ""
                    onPicked: v => card.page.setField(card.index, "vrr", v === "" ? null : v)
                }
            }
            SRow {
                label: "Match by description"
                sub: card.descPfx === "" ? "This monitor reports no description"
                     : card.shared ? "Shared with another monitor of the same description. Changes here are saved for " + (card.dr?.name ?? "") + " only"
                     : (card.descClash && !(card.dr?.byDesc ?? false) ? "Another connected monitor's description starts the same way"
                        : "Saves desc:" + card.descPfx + " instead of " + (card.dr?.name ?? "") + ", so the settings follow the monitor to another port")
                enabled: card.descPfx !== "" && (!card.descClash || (card.dr?.byDesc ?? false))
                changed: card.page.fieldChanged(card.index, ["byDesc"])
                onResetRequested: card.page.resetFields(card.index, ["byDesc"])
                SSwitch {
                    on: card.dr?.byDesc ?? false
                    onToggled: card.page.setField(card.index, "byDesc", !card.dr.byDesc)
                }
            }
            Note {
                visible: card.extras.length > 0
                text: "Also saved for this monitor and kept as they are: " + card.extras.join(", ")
            }
        }
    }
}
