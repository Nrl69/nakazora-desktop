pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.components
import qs.components.settings
import qs.services
import "controls"

// Lists of Hyprland options (groups of data/hypr-options.json), a card per section in two columns. Every option gets the
// control for its type. In a section with options marked `common` the others are folded under "More", except those that
// were changed. A dot next to a label = you changed it (click the dot to go back to the default).
// Adapted from HyprMod (GPL-3.0).
GridLayout {
    id: page
    property var groupIds: []          // e.g. ["general"]; empty = nothing
    property string filter: ""         // search text: every word must be in the label, description, keywords or key
    // the search shows every group at once, under each other: one section is built per turn of the event loop, so the
    // first typed letter isn't held back by a hundred rows
    property bool gradual: false
    property int ready: 0

    readonly property var groups: HyprConf.schema.groups.filter(g => groupIds.includes(g.id))
    readonly property var words: SettingsSearch.split(filter)
    readonly property bool searching: words.length > 0
    function matches(o: var): bool {
        return SettingsSearch.test(words, [o.label, o.description, o.keywords, o.key]);
    }
    // the search filters while typing: rows are made once and only shown or hidden per keystroke
    // (filtering the Repeater models would re-create every matching row on each key)
    readonly property bool anyHit: groups.some(g => g.sections.some(s => s.options.some(o => !o.managed_by && matches(o))))
    function depOk(o: var): bool {
        if (!o.depends_on) return true;
        const v = Draft.value(o.depends_on);
        return v === true || v === 1 || v === "1" || v === "true";
    }

    // the sections of the two columns: each goes to the one that is shorter so far
    readonly property var sides: {
        const out = [[], []], rows = [0, 0];
        for (const g of groups) {
            for (const s of g.sections) {
                const options = s.options.filter(o => !o.managed_by);
                const k = !gradual && rows[1] < rows[0] ? 1 : 0;
                out[k].push({ title: groups.length > 1 && s.label !== g.label ? g.label + " · " + s.label : s.label, more: s.more ?? "", options: options });
                const common = options.filter(o => o.common).length;
                rows[k] += 1.5 + (common ? common + 1 : options.length);
            }
        }
        return out;
    }
    columns: width < 820 || !sides[1].length ? 1 : 2
    uniformCellWidths: true
    columnSpacing: 14
    rowSpacing: 14

    Component.onCompleted: HyprConf.refreshCurrent()
    onSidesChanged: ready = 0
    Timer {
        interval: 1
        repeat: true
        running: page.gradual && page.ready < page.sides[0].length
        onTriggered: page.ready++
    }

    Repeater {
        model: page.sides
        ColumnLayout {
            id: side
            required property var modelData
            visible: modelData.length > 0
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 14
            Repeater {
                model: side.modelData
                Loader {
                    id: place
                    required property var modelData
                    required property int index
                    active: !page.gradual || index < page.ready
                    visible: item?.hit ?? false
                    Layout.fillWidth: true
                    Layout.preferredHeight: item?.implicitHeight ?? 0
                    sourceComponent: Section { group: place.modelData }
                }
            }
        }
    }

    component Section: SGroup {
        id: sec
        required property var group
        property bool open: false
        // the options above "More" and under it, decided once: a row doesn't move when it is changed
        property var shown: []
        property var folded: []
        Component.onCompleted: {
            const all = group.options;
            const rare = all.some(o => o.common) ? all.filter(o => !o.common && !Draft.isSet(o.key)) : [];
            folded = rare;
            shown = all.filter(o => !rare.includes(o));
        }
        readonly property bool hit: group.options.some(o => page.matches(o))
        title: group.title
        Repeater {
            model: sec.shown
            OptionRow {}
        }
        MoreHead {
            visible: sec.folded.length > 0 && !page.searching
            hint: sec.group.more
            open: sec.open
            onClicked: sec.open = !sec.open
        }
        Repeater {
            model: sec.open || page.searching ? sec.folded : []
            OptionRow {}
        }
    }

    component OptionRow: SRow {
        id: r
        required property var modelData
        readonly property var o: modelData
        readonly property var v: Draft.value(o.key)
        // typed text can't do harm before Save, so it is taken without Enter too
        readonly property bool waits: Draft.waitingOptions.has(o.key)
        visible: page.matches(o)
        label: o.label ?? o.key
        sub: o.description ?? ""
        changed: Draft.isSet(o.key)
        enabled: page.depOk(o)
        onResetRequested: Draft.reset(o.key)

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
            SSwitch { on: r.v === true || r.v === 1 || r.v === "1"; onToggled: Draft.set(r.o.key, !on) }
        }
        Component {
            id: rangeC
            SSlider {
                value: typeof r.v === "string" ? parseFloat(r.v) || 0 : (r.v ?? 0)
                from: r.o.min; to: r.o.max
                step: r.o.step ?? (r.o.type === "int" ? 1 : 0.01)
                unit: r.o.unit ?? ""
                onMoved: x => Draft.set(r.o.key, r.o.type === "int" ? Math.round(x) : x)
            }
        }
        Component {
            id: numC
            SField {
                savesOnLeave: r.waits
                width: 120
                text: String(typeof r.v === "string" ? r.v.split(" ")[0] : (r.v ?? ""))
                onEdited: t => { const n = Number(t); if (!isNaN(n)) Draft.set(r.o.key, r.o.type === "int" ? Math.round(n) : n); }
            }
        }
        Component {
            id: choiceC
            Dropdown {
                width: 170
                // choices without an id are indexes
                options: r.o.values.map((c, i) => ({ value: c.id !== undefined ? c.id : i, label: c.label }))
                current: r.o.values.some(c => c.id !== undefined) ? String(r.v ?? "") : Number(r.v ?? 0)
                onPicked: x => Draft.set(r.o.key, x)
            }
        }
        Component {
            id: strC
            SField { savesOnLeave: r.waits; width: 170; text: String(r.v ?? ""); onEdited: t => Draft.set(r.o.key, t) }
        }
        Component {
            id: vec2C
            SField {
                savesOnLeave: r.waits
                width: 120
                text: Array.isArray(r.v) ? r.v.join(" ") : String(r.v ?? "0 0")
                placeholder: "x y"
                onEdited: t => Draft.set(r.o.key, t)
            }
        }
        Component {
            id: gradC
            GradientEdit { savesOnLeave: r.waits; value: String(r.v ?? ""); onEdited: t => Draft.set(r.o.key, t) }
        }
        Component {
            id: kbC
            SField { savesOnLeave: r.waits; width: 170; text: String(r.v ?? ""); placeholder: "us,ara"; onEdited: t => Draft.set(r.o.key, t) }
        }
    }
}
