pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.components
import qs.components.settings
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            Choice {
                label: "Top bar"
                sub: Config.s.barMode === "off" ? "It still comes out for notifications, volume and panels." : ""
                keywords: "off notch island floating"
                key: "barMode"
                options: [{ label: "Off", value: "off" }, { label: "Notch", value: "notch" }, { label: "Floating", value: "island" }]
            }
            // one choice for two settings: whether the workspaces show, and how
            SettingRow {
                label: "Workspaces"
                keywords: "show workspaces off dots numbers 1 2 3 japanese 一 二 三"
                Segmented {
                    small: true
                    options: [{ label: "Off", value: "off" }, { label: "Dots", value: "dots" }, { label: "1 2 3", value: "numbers" }, { label: "一 二 三", value: "japanese" }]
                    current: Config.s.showWorkspaces ? Config.s.wsStyle : "off"
                    onPicked: v => {
                        Config.s.showWorkspaces = v !== "off";
                        if (v !== "off")
                            Config.s.wsStyle = v;
                    }
                }
            }
            Toggle { label: "Hide for full-screen windows"; sub: "Panels, volume and notifications still open."; keywords: "fullscreen games videos"; key: "hideOnFullscreen" }
        }
    }
    Side {
        Group {
            Range { label: "Height"; keywords: "bar height"; key: "barHeight"; from: 26; to: 48; unit: "px" }
            Range { label: "Corners"; keywords: "bar corner roundness radius rounding"; key: "barRadius"; from: 0; to: 24; unit: "px" }
            Range { label: "Gap to the edge"; sub: "Of a floating bar and dock, and of the widgets."; keywords: "distance floating island screen edge"; key: "gap"; from: 0; to: 30; unit: "px" }
            More {
                hint: "screen, narrowest width"
                keys: ["barScreen", "collapsedWidth"]
                Pick {
                    label: "Show on"
                    sub: "Island and dock. While this screen isn't connected they show on every one."
                    keywords: "monitor screen every " + Quickshell.screens.map(sc => sc.name + " " + sc.model).join(" ")
                    key: "barScreen"
                    options: [{ value: "", label: "Every screen" }, ...Quickshell.screens.map(sc => ({ value: sc.name, label: sc.name + (sc.model ? "  ·  " + sc.model : "") }))]
                        .concat(Config.s.barScreen && !Quickshell.screens.some(sc => sc.name === Config.s.barScreen) ? [{ value: Config.s.barScreen, label: Config.s.barScreen + "  ·  not connected" }] : [])
                }
                Range { label: "Narrowest width"; keywords: "minimum width bar"; key: "collapsedWidth"; from: 100; to: 900; unit: "px" }
            }
        }
    }
}
