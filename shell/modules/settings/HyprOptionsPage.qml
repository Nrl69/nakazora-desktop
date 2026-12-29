pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.components
import qs.components.settings
import qs.services

// Renders one or more option groups from data/hypr-options.json with the right
// control per type. A dot next to a label = you changed it (click the dot to reset to default).
// Adapted from HyprMod (GPL-3.0).
ColumnLayout {
    id: page
    property var groupIds: []          // e.g. ["general"]; empty = nothing
    property string filter: ""         // search text: every word must be in the label, description or key
    spacing: 12

    readonly property var groups: HyprConf.schema.groups.filter(g => groupIds.includes(g.id))
    readonly property var words: SettingsSearch.split(filter)
    function matches(o: var): bool {
        return SettingsSearch.test(words, [o.label, o.description, o.key]);
    }
    // the search filters while typing: rows are made once and only shown or hidden per keystroke
    // (filtering the Repeater models would re-create every matching row on each key)
    readonly property bool anyHit: groups.some(g => g.sections.some(s => s.options.some(o => !o.managed_by && matches(o))))
    function depOk(o: var): bool {
        if (!o.depends_on) return true;
        const v = HyprConf.value(o.depends_on);
        return v === true || v === 1 || v === "1" || v === "true";
    }

    Component.onCompleted: HyprConf.refreshCurrent()

    // gradual (the search, which shows every group): one group is built per turn of the event loop instead of all
    // of them at once, so the first typed letter isn't held back by hundreds of rows
    property bool gradual: false
    property int ready: 0
    onGroupsChanged: ready = 0
    Timer {
        interval: 1
        repeat: true
        running: page.gradual && page.ready < page.groups.length
        onTriggered: page.ready++
    }

    Repeater {
        model: page.groups
        Repeater {
            id: grp
            required property var modelData
            required property int index
            model: !page.gradual || grp.index < page.ready ? grp.modelData.sections : []
            SGroup {
                id: sec
                required property var modelData
                readonly property var opts: sec.modelData.options.filter(o => !o.managed_by)
                visible: opts.some(o => page.matches(o))
                title: (page.groups.length > 1 ? grp.modelData.label + " · " : "") + sec.modelData.label
                Repeater {
                    model: sec.opts
                    OptionRow {}
                }
            }
        }
    }

    component OptionRow: SRow {
        id: r
        required property var modelData
        readonly property var o: modelData
        readonly property var v: HyprConf.value(o.key)
        visible: page.matches(o)
        label: o.label ?? o.key
        sub: o.description ?? ""
        changed: HyprConf.isSet(o.key)
        enabled: page.depOk(o)
        onResetRequested: HyprConf.reset(o.key)

        Loader {
            sourceComponent: {
                switch (r.o.type) {
                case "bool": return boolC;
                case "int": case "float": return (r.o.min !== undefined && r.o.max !== undefined) ? rangeC : numC;
                case "choice": return choiceC;
                case "gradient": return gradC;
                case "vec2": return vec2C;
                case "keyboard_layouts": return kbC;
                default: return strC;
                }
            }
        }
        Component {
            id: boolC
            SSwitch { on: r.v === true || r.v === 1 || r.v === "1"; onToggled: HyprConf.set(r.o.key, !on) }
        }
        Component {
            id: rangeC
            SSlider {
                value: typeof r.v === "string" ? parseFloat(r.v) || 0 : (r.v ?? 0)
                from: r.o.min; to: r.o.max
                step: r.o.step ?? (r.o.type === "int" ? 1 : 0.01)
                onMoved: x => HyprConf.set(r.o.key, r.o.type === "int" ? Math.round(x) : x)
            }
        }
        Component {
            id: numC
            SField {
                width: 120
                text: String(typeof r.v === "string" ? r.v.split(" ")[0] : (r.v ?? ""))
                onEdited: t => { const n = Number(t); if (!isNaN(n)) HyprConf.set(r.o.key, r.o.type === "int" ? Math.round(n) : n); }
            }
        }
        Component {
            id: choiceC
            Dropdown {
                width: 240
                // choices without an id are indexes
                options: r.o.values.map((c, i) => ({ value: c.id !== undefined ? c.id : i, label: c.label }))
                current: r.o.values.some(c => c.id !== undefined) ? String(r.v ?? "") : Number(r.v ?? 0)
                onPicked: x => HyprConf.set(r.o.key, x)
            }
        }
        Component {
            id: strC
            SField { width: 240; text: String(r.v ?? ""); onEdited: t => HyprConf.set(r.o.key, t) }
        }
        Component {
            id: vec2C
            SField {
                width: 120
                text: Array.isArray(r.v) ? r.v.join(" ") : String(r.v ?? "0 0")
                placeholder: "x y"
                onEdited: t => HyprConf.set(r.o.key, t)
            }
        }
        Component {
            id: gradC
            GradientEdit { value: String(r.v ?? ""); onEdited: t => HyprConf.set(r.o.key, t) }
        }
        Component {
            id: kbC
            SField { width: 240; text: String(r.v ?? ""); placeholder: "us,ara"; onEdited: t => HyprConf.set(r.o.key, t) }
        }
    }

    // gradient: up to 4 colour swatches + angle. Value format: "rgba(rrggbbaa) rgba(...) 45deg"
    component GradientEdit: Row {
        id: ge
        property string value
        signal edited(string text)
        spacing: 6
        readonly property var cols: (value.match(/rgba?\([0-9a-fA-F]{6,8}\)|0x[0-9a-fA-F]{8}/g) ?? [])
        readonly property int angle: parseInt((value.match(/(-?\d+)deg/) ?? [0, 0])[1])
        function hexOf(c: string): string {
            const m = c.match(/([0-9a-fA-F]{6,8})/);
            if (!m) return "#ffffff";
            let h = m[1];
            if (c.startsWith("0x")) h = h.slice(2) + h.slice(0, 2);   // 0xAARRGGBB -> RRGGBBAA
            return "#" + h.slice(6, 8) + h.slice(0, 6);                 // Qt wants #AARRGGBB
        }
        function emit(newCols: var, newAngle: int): void {
            edited(newCols.join(" ") + " " + newAngle + "deg");
        }
        Repeater {
            model: ge.cols
            Rectangle {
                id: sw
                required property string modelData
                required property int index
                width: 26; height: 26; radius: 13
                anchors.verticalCenter: parent.verticalCenter
                color: ge.hexOf(modelData)
                border.width: 1; border.color: Theme.containerHigh
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: m => {
                        if (m.button === Qt.RightButton && ge.cols.length > 1) {
                            ge.emit(ge.cols.filter((_, i) => i !== sw.index), ge.angle);
                        } else {
                            edit.idx = sw.index;
                            const c = ge.hexOf(sw.modelData);   // #AARRGGBB, or #RRGGBB
                            edit.text = c.length === 9 ? c.slice(3) + c.slice(1, 3) : c.slice(1);
                            edit.visible = true;
                        }
                    }
                }
            }
        }
        SButton { icon: "add"; visible: ge.cols.length < 4; onClicked: ge.emit([...ge.cols, ge.cols[ge.cols.length - 1] ?? "rgba(ffffffff)"], ge.angle) }
        SField {
            id: edit
            property int idx: -1
            visible: false
            width: 110
            placeholder: "rrggbbaa"
            mono: true
            onEdited: t => {
                const h = t.replace(/[^0-9a-fA-F]/g, "");
                if (h.length === 6 || h.length === 8) {
                    const c = ge.cols.slice();
                    c[idx] = "rgba(" + (h.length === 6 ? h + "ff" : h) + ")";
                    ge.emit(c, ge.angle);
                }
                visible = false;
            }
        }
        SField { width: 64; text: ge.angle + "°"; onEdited: t => ge.emit(ge.cols, parseInt(t) || 0) }
    }
}
