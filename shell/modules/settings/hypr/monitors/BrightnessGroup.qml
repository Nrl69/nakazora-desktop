pragma ComponentBehavior: Bound
import QtQuick
import qs.components.settings
import qs.services
import "model.js" as Model

// DDC/CI brightness sliders, one per monitor that has it. Used by MonitorsPage.
// Adapted from HyprMod (GPL-3.0).
SGroup {
    id: group
    required property var live          // hyprctl's monitors, for the names
    readonly property var ddcNames: Object.keys(Displays.ddc ?? {}).sort()

    function brightLabel(name: string): string {
        const m = (Displays.monitors ?? []).find(x => x.name === name) ?? Model.liveOf(group.live, name);
        const t = m ? ((m.make ?? "") + " " + (m.model ?? "")).trim() : "";
        return t || name;
    }

    visible: group.ddcNames.length > 0
    title: "Brightness"
    Repeater {
        model: group.ddcNames
        SRow {
            id: br
            required property string modelData
            label: group.brightLabel(br.modelData)
            sub: br.modelData + " · DDC/CI"
            enabled: Displays.brightness[br.modelData] !== undefined
            SSlider {
                from: 0; to: 100; step: 1; unit: "%"
                value: Displays.brightness[br.modelData] ?? 0
                onMoved: v => Displays.setBrightness(br.modelData, Math.round(v))
            }
        }
    }
}
