pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.components.settings
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            // one slider for two settings: 0 switches transparency off, anything above sets the opacity
            SettingRow {
                label: "Transparency"
                sub: "Island, dock, panels and this window. What is behind them is blurred."
                keywords: "opacity blur glass see-through solid"
                SSlider {
                    value: Draft.s.transparency ? Math.round((1 - Draft.s.opacity) * 100) : 0
                    to: 70
                    readout: value > 0 ? value + " %" : "Off"
                    onMoved: v => {
                        if (v < 3) {
                            Draft.s.transparency = false;
                        } else {
                            Draft.s.opacity = (100 - v) / 100;
                            Draft.s.transparency = true;
                        }
                    }
                }
            }
            Toggle { label: "Black island"; sub: "Instead of the colour scheme's own shade."; key: "blackIsland" }
            Range { label: "Corner rounding"; keywords: "radius panels"; key: "rounding"; from: 8; to: 30; unit: "px" }
            More {
                hint: "font, round screen corners"
                keys: ["font", "screenCorners"]
                TextSetting { label: "Font"; key: "font" }
                Toggle { label: "Round screen corners"; sub: "Takes about 100 MB of memory with NVIDIA."; keywords: "rounded"; key: "screenCorners" }
            }
        }
    }
    // how see-through the windows of an app are (a Hyprland rule per app, applied live)
    Side {
        Group {
            title: "See-through apps"
            SettingRow {
                id: noApps
                label: "No app is open"
                sub: "Open apps are listed here."
                keywords: "window transparency per app opacity"
                hit: apps.count === 0 && SettingsSearch.matches([label, keywords])
            }
            Repeater {
                id: apps
                model: [...new Set([...Hypr.openClasses, ...Object.keys(Draft.s.appOpacity ?? {})])].sort()
                SettingRow {
                    id: app
                    required property string modelData
                    readonly property bool on: (Draft.s.appOpacity ?? {})[modelData] !== undefined
                    readonly property real amount: on ? Draft.s.appOpacity[modelData] : 0.85
                    function save(value: var): void {
                        const all = Object.assign({}, Draft.s.appOpacity ?? {});
                        if (value === undefined)
                            delete all[app.modelData];
                        else
                            all[app.modelData] = value;
                        Draft.s.appOpacity = all;
                        Draft.app = app.modelData;
                    }
                    label: DesktopEntries.heuristicLookup(app.modelData)?.name ?? app.modelData
                    keywords: app.modelData + " " + noApps.keywords
                    Row {
                        spacing: 14
                        SSlider {
                            visible: app.on
                            anchors.verticalCenter: parent.verticalCenter
                            width: 170
                            value: 100 - Math.round(app.amount * 100)
                            to: 70
                            unit: "%"
                            onMoved: v => app.save((100 - v) / 100)
                        }
                        SSwitch { anchors.verticalCenter: parent.verticalCenter; on: app.on; onToggled: app.save(app.on ? undefined : 0.85) }
                    }
                }
            }
        }
    }
}
