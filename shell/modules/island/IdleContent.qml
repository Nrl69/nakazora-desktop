pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.SystemTray
import qs
import qs.components
import qs.services

// Resting island: workspaces · clock · status icons. Scroll anywhere on it to change workspace.
Item {
    id: root
    property HyprlandMonitor monitor
    // the settings it follows; the preview in the Settings window shows it with the unsaved ones
    property var conf: Config.s
    // false while the bar is put away (off, or hidden for a full-screen app): the song's level bars and
    // scrolling title stop then
    property bool live: true
    // an icon under the pointer widens to show its value (volume, Wi-Fi name...): `hoverPart` is which one
    // (its panel name). Island.qml's measuring copy of the bar can't be hovered; it widens the one named in
    // `expand` instead, so the island grows with the bar.
    property string expand: ""
    readonly property string hoverPart: [bellPart, netPart, volPart, batPart].find(p => p.expanded)?.panel ?? ""
    implicitWidth: row.implicitWidth
    implicitHeight: root.conf.barHeight

    readonly property int activeWs: monitor?.activeWorkspace?.id ?? 1
    readonly property var wsIds: {
        const ids = Hyprland.workspaces.values.filter(w => w.id > 0 && w.monitor === root.monitor).map(w => w.id);
        const n = Math.max(5, ...ids);
        return Array.from({ length: n }, (_, i) => i + 1);
    }
    readonly property var occupied: Hyprland.workspaces.values.filter(w => w.toplevels.values.length > 0).map(w => w.id)
    readonly property var kanji: ["〇", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
    function wsLabel(id: int): string {
        if (root.conf.wsStyle === "japanese")
            return id <= 10 ? kanji[id] : (id < 20 ? "十" + kanji[id - 10] : String(id));
        return String(id);
    }
    function go(target: string): void {
        Hyprland.dispatch(Hyprland.usingLua ? `hl.dsp.focus({ workspace = "${target}" })` : `workspace ${target}`);
    }

    SystemClock {
        id: clock
        precision: root.conf.showSeconds || /s/.test(root.conf.clockCustom) ? SystemClock.Seconds : SystemClock.Minutes
    }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 4

        Part {
            id: wsPart
            visible: root.conf.showWorkspaces
            square: false
            Row {
                id: wsRow
                spacing: root.conf.wsStyle === "dots" ? 5 : 2
                Repeater {
                    model: root.wsIds
                    Item {
                        id: ws
                        required property int modelData
                        readonly property bool active: modelData === root.activeWs
                        readonly property bool used: root.occupied.includes(modelData)
                        readonly property bool dots: root.conf.wsStyle === "dots"
                        width: dots ? (active ? 18 : 7) : Math.max(20, label.implicitWidth + 10)
                        height: dots ? 7 : 22
                        anchors.verticalCenter: parent.verticalCenter
                        Behavior on width { Anim {} }

                        Rectangle {
                            anchors.fill: parent
                            radius: height / 2
                            color: ws.dots
                                ? (ws.active ? Theme.primary : (ws.used ? Theme.text : Qt.alpha(Theme.text, 0.3)))
                                : (ws.active ? Theme.primary : "transparent")
                            Behavior on color { CAnim {} }
                        }
                        Txt {
                            id: label
                            visible: !ws.dots
                            anchors.centerIn: parent
                            text: root.wsLabel(ws.modelData)
                            font.family: root.conf.wsStyle === "japanese" ? Theme.numeralFont : root.conf.font
                            font.pixelSize: root.conf.wsStyle === "japanese" ? 13 : 12
                            font.weight: ws.active ? Font.Bold : Font.Medium
                            color: ws.active ? Theme.primaryText : (ws.used ? Theme.text : Qt.alpha(Theme.text, 0.35))
                        }
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -3
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.go(String(ws.modelData))
                        }
                    }
                }
            }
        }

        Part {
            id: clockPart
            square: false
            // the gap to the workspaces is the hover-to-expand zone below, which needs this width
            Layout.leftMargin: wsPart.visible ? 10 : 0
            Txt {
                id: clockTxt
                text: Qt.formatDateTime(clock.date, Clock.time(root.conf.showSeconds, root.conf)) + (root.conf.showDate ? "  ·  " + Qt.formatDateTime(clock.date, Clock.date(root.conf)) : "")
                font.family: root.conf.font
                font.pixelSize: root.conf.clockSize
                font.weight: root.conf.clockWeight
                font.features: { "tnum": 1 }
            }
        }

        // the song a music player plays (services/Media.qml): title and artist scroll by, with small level
        // bars. The bar grows wider for it. Hovering it opens the music card, a click opens the player's window.
        Part {
            id: nowPart
            square: false
            clickable: true
            onClicked: Media.openApp(Media.music)
            visible: Media.musicLive && Media.music !== null
            enabled: root.live
            Row {
                spacing: 9
                Marquee {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, 170)
                    text: [Media.music?.trackTitle ?? "", Media.music?.trackArtist ?? ""].filter(x => x).join("  ·  ")
                    pixelSize: 12
                    weight: Font.Medium
                }
                LevelBars {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.conf.musicBars
                    player: Media.music
                    implicitHeight: 13
                }
            }
        }

        Part {
            id: bellPart
            panel: "notifs"
            label: root.conf.dnd ? "Do not disturb" : Notifs.list.length > 0 ? Notifs.list.length + " new" : "No new"
            Icon {
                text: root.conf.dnd ? "notifications_off" : "notifications"
                size: 16
                color: Notifs.list.length > 0 || root.conf.dnd ? Theme.text : Theme.subtext
                // unread dot (the bell itself always shows: it opens the notification centre)
                Rectangle {
                    visible: Notifs.list.length > 0 && !root.conf.dnd
                    x: parent.width - 4; y: -1
                    width: 6; height: 6; radius: 3
                    color: Theme.primary
                }
            }
        }
        Part {
            id: netPart
            panel: "network"
            label: Net.wired ? "Wired" : !Net.online ? "Offline" : ((Net.wifi?.networks?.values ?? []).find(n => n.connected)?.name || "Wi-Fi")
            Icon {
                readonly property real strength: Net.wifi?.connected ? ((Net.wifi.networks?.values ?? []).find(n => n.connected)?.signalStrength ?? 1) : 1
                text: Net.wired ? "lan"
                    : !Net.online ? "wifi_off"
                    : strength < 0.3 ? "wifi_1_bar" : strength < 0.55 ? "wifi_2_bar" : strength < 0.8 ? "wifi_3_bar" : "wifi"
                size: 16
            }
        }
        Part {
            id: volPart
            panel: "mixer"
            label: Audio.muted ? "Muted" : Math.round(Audio.volume * 100) + "%"
            handlesWheel: true
            onWheel: w => Audio.setVolume(Audio.volume + (w.angleDelta.y > 0 ? 0.05 : -0.05))
            Icon {
                text: Audio.muted ? "volume_off" : (Audio.volume > 0.5 ? "volume_up" : (Audio.volume > 0 ? "volume_down" : "volume_mute"))
                size: 16
            }
        }
        Part {
            id: batPart
            panel: "battery"
            visible: Batteries.any
            label: Batteries.lowest < 0 ? "" : Batteries.lowest + "%" + (Batteries.devices.find(d => d.percent === Batteries.lowest)?.charging ? " · charging" : "")
            Icon {
                text: Batteries.iconFor(Batteries.lowest, false)
                size: 16
                color: Batteries.lowest >= 0 && Batteries.lowest <= 15 ? Theme.error : Theme.text
            }
        }
        // system tray: only when an app has a tray icon (Steam, Discord…); points down while open
        Part {
            panel: "tray"
            visible: SystemTray.items.values.length > 0
            Icon {
                text: "keyboard_arrow_up"
                size: 18
                color: Theme.subtext
                rotation: Panels.open === "tray" ? 180 : 0
                Behavior on rotation { Anim {} }
            }
        }
    }

    // the hover-to-expand zone: only the gap between the workspaces and the clock
    readonly property bool zoneHovered: zoneHover.hovered
    readonly property bool songHovered: nowPart.visible && nowPart.hovered
    Item {
        x: row.x + (wsPart.visible ? wsPart.x + wsPart.width : 0)
        width: Math.max(0, row.x + clockPart.x - x)
        height: parent.height
        HoverHandler { id: zoneHover }
    }

    // click empty space → control centre; scroll → previous/next workspace
    MouseArea {
        anchors.fill: parent
        z: -1
        onClicked: Panels.toggle("control")
        onWheel: w => root.go(w.angleDelta.y > 0 ? "-1" : "+1")
    }

    // one part of the bar in its own small square: lights up on hover (and while its panel is open),
    // a click opens its panel. Icon parts are squares; text parts (workspaces, clock) grow with their content.
    component Part: Item {
        id: part
        property string panel
        property bool square: true
        // only the volume part uses the wheel; the others pass it on to the bar (workspace switching)
        property bool handlesWheel: false
        signal wheel(var w)
        // a part without a panel can still be clicked (the song: opens the player)
        property bool clickable: false
        signal clicked()
        default property alias content: inner.data
        readonly property bool open: panel !== "" && Panels.open === panel
        readonly property bool hovered: area.containsMouse
        // an icon's value, shown beside it while the pointer rests on it a moment (not while passing over)
        property string label: ""
        property bool rested: false
        readonly property bool expanded: square && label !== "" && (part.enabled ? rested : root.expand === panel)
        onHoveredChanged: {
            if (hovered) {
                rest.restart();
            } else {
                rest.stop();
                rested = false;
            }
        }
        Timer { id: rest; interval: 150; onTriggered: part.rested = true }
        Layout.alignment: Qt.AlignVCenter
        implicitHeight: root.conf.barHeight - 8
        implicitWidth: square ? implicitHeight + (expanded ? valueTxt.implicitWidth + 8 : 0) : inner.childrenRect.width + 18
        // (the measuring copy jumps straight to the new width: the island's own spring animates it)
        Behavior on implicitWidth { enabled: part.enabled && part.square; Anim {} }
        // (icons only: the value is revealed as the part widens; workspaces and clock may overflow)
        clip: square

        Rectangle {
            anchors.fill: parent
            // a little inside the bar's own corner so the two curves look concentric
            radius: Math.min(height / 2, Math.max(4, root.conf.barRadius - 3))
            color: part.open ? Theme.containerHigh : (area.containsMouse ? Qt.alpha(Theme.containerHigh, 0.6) : Qt.alpha(Theme.containerHigh, 0))
            Behavior on color { CAnim {} }
        }
        // under the content, so the workspace buttons inside still get their own clicks
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: part.panel !== "" || part.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: part.panel !== "" ? Panels.toggle(part.panel) : part.clicked()
            onWheel: w => {
                if (part.handlesWheel)
                    part.wheel(w);
                else
                    w.accepted = false;
            }
        }
        Item {
            id: inner
            // an icon keeps its place in the left square while the value opens beside it
            x: part.square ? (part.implicitHeight - width) / 2 : (part.width - width) / 2
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }
        Txt {
            id: valueTxt
            visible: part.square && part.label !== ""
            x: part.implicitHeight - 2
            anchors.verticalCenter: parent.verticalCenter
            text: part.label
            font.pixelSize: 12
            font.weight: Font.Medium
            font.features: { "tnum": 1 }
            opacity: part.expanded ? 1 : 0
            Behavior on opacity { Anim { spring: false; ms: 150 } }
        }
    }
}
