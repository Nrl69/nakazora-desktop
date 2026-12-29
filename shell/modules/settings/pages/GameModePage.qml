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
        Toggle { label: "Game mode"; sub: "While a game is open, switch off what costs performance. Everything goes back when the game closes."; key: "gameMode" }
        SettingRow {
            keywords: "Game open now running"
            implicitHeight: 40
            Txt {
                x: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 28; elide: Text.ElideRight
                text: Game.running ? "Open now: " + Game.what + (Game.active ? "  —  game mode is on" : "") : "No game open right now"
                color: Game.active ? Theme.primary : Theme.subtext
                font.pixelSize: 12
            }
        }
    }
    Group {
        opacity: Config.s.gameMode ? 1 : 0.45
        enabled: Config.s.gameMode
        Toggle { label: "Animations off"; sub: "The shell's and Hyprland's (windows, workspaces)."; keywords: "game"; key: "gameAnimations" }
        Toggle { label: "Blur and shadows off"; sub: "The shell's blur, and Hyprland's blur and window shadows."; keywords: "game"; key: "gameBlur" }
        Toggle { label: "Transparency off"; sub: "Solid island, dock and panels."; keywords: "game"; key: "gameTransparency" }
        Toggle { label: "Performance power profile"; sub: "Your profile comes back afterwards (unless you changed it during the game)."; keywords: "game"; key: "gamePower" }
        Toggle { label: "Hold notification pop-ups"; sub: "They still go to the list in the control centre."; keywords: "game"; key: "gameDnd" }
    }
    Group {
        SettingRow {
            id: gameHdr
            label: "What counts as a game"
            sub: "Windows with Hyprland's \"game\" tag (your rules tag Steam games, gamescope, osu!, Sober, PCSX2 and RPCS3), plus the apps below. Click an open app to add or remove it."
            implicitHeight: gl.implicitHeight + 24
            RowLabel {
                id: gl
                anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 28
                label: gameHdr.label
                sub: gameHdr.sub
            }
        }
        SettingRow {
            // the app pills belong to the row above; they show with it, or when one of them matches
            hit: gameHdr.hit || SettingsSearch.matches([gameFlow.names])
            implicitHeight: gameFlow.implicitHeight + 20
            Flow {
                id: gameFlow
                // open apps first, then classes already in the list that aren't open
                readonly property var classes: [...new Set([...Hypr.openClasses.map(c => "^" + c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$"), ...(Config.s.gameClasses ?? [])])]
                readonly property string names: classes.join(" ")
                x: 14; y: 6
                width: parent.width - 28
                spacing: 6
                Repeater {
                    model: gameFlow.classes
                    Pill {
                        id: gp
                        required property string modelData
                        readonly property bool on: (Config.s.gameClasses ?? []).includes(modelData)
                        text: modelData.replace(/^\^|\$$/g, "").replace(/\\(.)/g, "$1") + (on ? "  ✓" : "  +")
                        primary: on
                        onClicked: {
                            const l = (Config.s.gameClasses ?? []).filter(x => x !== modelData);
                            if (!on)
                                l.push(modelData);
                            Config.s.gameClasses = l;
                        }
                    }
                }
            }
        }
    }
}
