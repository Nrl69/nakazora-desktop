pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            Toggle {
                label: "Game mode"
                sub: !Game.running ? "Everything comes back when the game closes." : "Open now: " + Game.what + (Game.active ? ". Game mode is on." : ".")
                keywords: "open now running"
                key: "gameMode"
            }
        }
        Group {
            title: "While a game is open"
            enabled: Config.s.gameMode
            Toggle { label: "Animations off"; keywords: "game windows workspaces"; key: "gameAnimations" }
            Toggle { label: "Blur and shadows off"; keywords: "game"; key: "gameBlur" }
            Toggle { label: "Transparency off"; keywords: "game solid"; key: "gameTransparency" }
            Toggle { label: "Performance power profile"; keywords: "game"; key: "gamePower" }
            Toggle { label: "Hold notification pop-ups"; sub: "They still go to the list."; keywords: "game"; key: "gameDnd" }
        }
    }
    Side {
        Group {
            title: "What counts as a game"
            // open apps first, then the ones in the list that aren't open
            SettingRow {
                id: games
                readonly property var chosen: Config.s.gameClasses ?? []
                readonly property var classes: [...new Set([...Hypr.openClasses.map(c => "^" + c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$"), ...chosen])]
                label: "Apps"
                sub: "Steam games, gamescope, osu!, Sober, PCSX2 and RPCS3 always count. Click an open app to add it."
                keywords: "game " + classes.join(" ")
                below: Flow {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: games.classes
                        Pill {
                            id: app
                            required property string modelData
                            readonly property bool on: games.chosen.includes(modelData)
                            text: modelData.replace(/^\^|\$$/g, "").replace(/\\(.)/g, "$1")
                            icon: on ? "check" : "add"
                            primary: on
                            onClicked: Config.s.gameClasses = on ? games.chosen.filter(c => c !== modelData) : [...games.chosen, modelData]
                        }
                    }
                }
            }
        }
    }
}
