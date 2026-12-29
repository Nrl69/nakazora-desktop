pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services
import "../controls"

ColumnLayout {
    spacing: 12
    Group {
        // one slider for two settings: 0 switches transparency off, anything above sets the opacity
        SettingRow {
            id: tr
            label: "Transparency"
            sub: "0 = solid. Above 0 the island, dock and panels are see-through, with what's behind them blurred."
            keywords: "opacity blur"
            implicitHeight: 84
            readonly property real amount: Config.s.transparency ? Math.round((1 - Config.s.opacity) * 100) / 100 : 0
            RowLabel { x: 14; y: 10; width: parent.width - 120; label: tr.label; sub: tr.sub }
            Txt { anchors.right: parent.right; anchors.rightMargin: 14; y: 10; text: tr.amount > 0 ? Math.round(tr.amount * 100) + " %" : "Off"; color: Theme.subtext }
            ValueBar {
                x: 14; y: 60; width: parent.width - 28
                frac: tr.amount / 0.7
                onChangedTo: f => {
                    const a = Math.round(f * 70) / 100;   // 0 … 70 % see-through
                    if (a < 0.03) {
                        Config.s.transparency = false;
                    } else {
                        Config.s.opacity = 1 - a;
                        Config.s.transparency = true;
                    }
                }
            }
        }
    }
    Group {
        Toggle { label: "Black island"; sub: "Off = use the theme's surface colour."; key: "blackIsland" }
        Toggle { label: "Rounded screen corners"; sub: "Adds 4 small windows per screen (~100 MB of memory on NVIDIA)."; key: "screenCorners" }
        Range { label: "Corner rounding"; key: "rounding"; from: 8; to: 30; unit: "px" }
        TextSetting { label: "Font"; key: "font" }
    }
    // per-app window transparency (a Hyprland rule per app, applied live)
    Group {
        SettingRow {
            id: perAppRow
            label: "Window transparency per app"
            sub: "Open apps are listed; turn one on and set how see-through its windows are."
            keywords: "opacity"
            implicitHeight: Math.max(52, perAppLabel.implicitHeight + 20)
            RowLabel { id: perAppLabel; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 28
                label: perAppRow.label; sub: perAppRow.sub }
        }
        Repeater {
            model: [...new Set([...Hypr.openClasses, ...Object.keys(Config.s.appOpacity ?? {})])].sort()
            SettingRow {
                id: ar
                required property string modelData
                readonly property bool on: (Config.s.appOpacity ?? {})[modelData] !== undefined
                readonly property real val: on ? Config.s.appOpacity[modelData] : 0.85
                label: DesktopEntries.heuristicLookup(ar.modelData)?.name ?? ar.modelData
                keywords: ar.modelData
                // an app is found by its name, and they all show when the section itself matches
                hit: SettingsSearch.matches([ar.label, ar.keywords]) || perAppRow.hit
                implicitHeight: 52
                Txt { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: ar.label; width: 170 }
                ValueBar {
                    x: 200; anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 330
                    opacity: ar.on ? 1 : 0.35
                    frac: (ar.val - 0.3) / 0.7
                    onChangedTo: f => {
                        const m = Object.assign({}, Config.s.appOpacity ?? {});
                        m[ar.modelData] = Math.round((0.3 + f * 0.7) * 100) / 100;
                        Config.s.appOpacity = m;
                    }
                }
                Txt { anchors.right: sw.left; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: Math.round(ar.val * 100) + "%"; color: Theme.subtext }
                Switch {
                    id: sw
                    anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                    on: ar.on
                    onToggled: {
                        const m = Object.assign({}, Config.s.appOpacity ?? {});
                        if (ar.on) delete m[ar.modelData]; else m[ar.modelData] = 0.85;
                        Config.s.appOpacity = m;
                    }
                }
            }
        }
    }
}
