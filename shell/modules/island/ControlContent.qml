pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import qs
import qs.components
import qs.services

// Control centre: tiles, volume, media card, notifications.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()
    readonly property var player: Media.active
    // closes any open menu; returns true if one was open (so the click does nothing else)
    function closeMenus(): bool {
        const was = audioMenu.visible || btMenu.visible;
        audioMenu.visible = false;
        btMenu.visible = false;
        return was;
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            Txt { text: "Control Center"; font.pixelSize: 17; font.weight: Font.DemiBold; Layout.fillWidth: true }
            IconButton { icon: "settings"; size: 32; iconSize: 18; onClicked: { Panels.settings = true; Panels.close(); } }
            IconButton { icon: "palette"; size: 32; iconSize: 18; onClicked: Panels.open = "theme" }
            IconButton { icon: "wallpaper"; size: 32; iconSize: 18; onClicked: Panels.open = "wallpaper" }
            IconButton { icon: "power_settings_new"; size: 32; iconSize: 18; onClicked: Panels.open = "power" }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 8
            rowSpacing: 8
            Tile {
                Layout.fillWidth: true
                icon: Net.online ? "wifi" : "wifi_off"
                title: Net.label
                subtitle: Net.online ? "Connected" : "Off"
                on: Net.online
                enabled_: Net.dev !== null
                onClicked: { if (!root.closeMenus()) Net.toggleNetwork(); }
            }
            Tile {
                Layout.fillWidth: true
                icon: Audio.muted ? "volume_off" : "volume_up"
                title: "Audio"
                subtitle: Audio.sinkName
                on: !Audio.muted
                // left click with a menu open only closes the menu
                onClicked: { if (!root.closeMenus()) Audio.toggleMute(); }
                onRightClicked: { const was = audioMenu.visible; root.closeMenus(); audioMenu.visible = !was; }
            }
            Tile {
                Layout.fillWidth: true
                icon: "bluetooth"
                title: "Bluetooth"
                subtitle: !Net.btAvailable ? "No adapter" : !Net.btOn ? "Off" : Net.btConnected.length ? Net.btConnected.map(d => d.name).join(", ") : "On"
                on: Net.btOn
                enabled_: Net.btAvailable
                onClicked: { if (!root.closeMenus()) Net.bt.enabled = !Net.bt.enabled; }
                onRightClicked: { const was = btMenu.visible; root.closeMenus(); btMenu.visible = !was; }
            }
            Tile {
                Layout.fillWidth: true
                icon: Config.s.dnd ? "do_not_disturb_on" : "do_not_disturb_off"
                title: "Do Not Disturb"
                subtitle: Config.s.dnd ? "On" : "Off"
                on: Config.s.dnd
                onClicked: { if (!root.closeMenus()) Config.s.dnd = !Config.s.dnd; }
            }
            Tile {
                Layout.fillWidth: true
                icon: Theme.light ? "light_mode" : "dark_mode"
                title: Theme.light ? "Light" : "Dark"
                subtitle: Config.s.scheme === "dynamic" ? "Wallpaper colours" : "Fixed by scheme"
                on: !Theme.light
                enabled_: Config.s.scheme === "dynamic"
                onClicked: { if (!root.closeMenus()) Config.s.mode = Theme.light ? "dark" : "light"; }
            }
            Tile {
                Layout.fillWidth: true
                icon: "coffee"
                title: "Keep awake"
                subtitle: Panels.caffeine ? "On" : "Off"
                on: Panels.caffeine
                onClicked: { if (!root.closeMenus()) Panels.caffeine = !Panels.caffeine; }
            }
        }

        // power profile (power-profiles-daemon)
        Segmented {
            Layout.fillWidth: true
            options: [
                { label: "Saver", value: PowerProfile.PowerSaver, icon: "nest_eco_leaf" },
                { label: "Balanced", value: PowerProfile.Balanced, icon: "balance" },
                { label: "Performance", value: PowerProfile.Performance, icon: "bolt" }
            ]
            current: PowerProfiles.profile
            onPicked: v => PowerProfiles.profile = v
        }

        Slider {
            Layout.fillWidth: true
            icon: Audio.muted ? "volume_off" : "volume_up"
            value: Audio.muted ? 0 : Audio.volume
            onMoved: v => Audio.setVolume(v)
        }

        // media card: cover art fills it (same style as the lock screen); click the cover = media centre
        MediaCard {
            Layout.fillWidth: true
            Layout.preferredHeight: 128
            visible: root.player !== null
            player: root.player
        }

        RowLayout {
            Layout.fillWidth: true
            Txt { text: "Notifications"; font.pixelSize: 12; color: Theme.subtext; Layout.fillWidth: true }
            Txt {
                text: "Clear"
                visible: Notifs.list.length > 0
                font.pixelSize: 12
                color: Theme.primary
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.clear() }
            }
        }
        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 6
            // ScriptModel diffs the array: only changed rows are created/destroyed (a plain JS array rebuilds
            // every delegate on each change) and the add/remove/displaced transitions below can run
            model: ScriptModel { values: Notifs.list; objectProp: "uid" }
            add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Config.animations ? 200 : 0; easing.type: Easing.OutCubic } }
            // none while animations are off (game mode): with a 0 ms remove transition Qt 6.12 keeps every
            // second row on screen when several go in the same frame ("Clear", an app closing a few)
            remove: Config.animations ? removeT : null
            Transition { id: removeT; NumberAnimation { property: "opacity"; to: 0; duration: 150; easing.type: Easing.OutCubic } }
            displaced: Transition {
                Anim { property: "y"; spring: false; ms: 250 }
                // finish an interrupted add so a row is never left part-transparent
                NumberAnimation { property: "opacity"; to: 1; duration: Config.animations ? 150 : 0 }
            }
            Txt {
                visible: Notifs.list.length === 0
                text: "No notifications"
                color: Theme.subtext
            }
            // drag one to the right: a short drag shows options (Open, Mute app, Clear), a long one clears it
            delegate: SwipeRow {
                id: nd
                required property var modelData
                entry: modelData
                width: ListView.view.width
                height: 58
                onCleared: Notifs.dismiss(nd.modelData)
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 10
                    NotifIcon { entry: nd.modelData; Layout.preferredWidth: 38; Layout.preferredHeight: 38 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Txt { Layout.fillWidth: true; text: nd.modelData.summary; font.weight: Font.DemiBold }
                        Txt { Layout.fillWidth: true; text: nd.modelData.body; font.pixelSize: 11; color: Theme.subtext; textFormat: Text.PlainText }
                    }
                    Icon {
                        text: "close"
                        size: 16
                        color: Theme.subtext
                        MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.dismiss(nd.modelData) }
                    }
                }
            }
        }
    }

    // right-click Audio: pick the output device
    Rectangle {
        id: audioMenu
        visible: false
        z: 10
        // fade in instead of popping; restarts from 0 every time the menu is shown
        NumberAnimation on opacity { running: audioMenu.visible; from: 0; to: 1; duration: Config.animations ? 150 : 0; easing.type: Easing.OutCubic }
        x: parent.width / 2 - 8
        y: 112
        width: parent.width / 2 - 8
        height: Math.min(260, col.implicitHeight + 16)
        radius: 18
        color: Theme.island
        border.width: 1
        border.color: Theme.containerHigh
        HoverHandler { onHoveredChanged: if (!hovered) audioMenu.visible = false }
        readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)
        Flickable {
            anchors.fill: parent
            anchors.margins: 8
            contentHeight: col.implicitHeight
            clip: true
            Column {
                id: col
                width: parent.width
                spacing: 2
                Txt { text: "Output"; font.pixelSize: 11; color: Theme.subtext; leftPadding: 8; height: 22 }
                Repeater {
                    model: audioMenu.sinks
                    Rectangle {
                        id: sinkRow
                        required property var modelData
                        readonly property bool on: modelData === Pipewire.defaultAudioSink
                        width: col.width
                        height: 38
                        radius: 12
                        color: on ? Theme.primary : (sm.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0))
                        Behavior on color { CAnim {} }
                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            x: 8
                            spacing: 8
                            Icon { anchors.verticalCenter: parent.verticalCenter; text: sinkRow.on ? "check_circle" : "speaker"; size: 16; fill: 1; color: sinkRow.on ? Theme.primaryText : Theme.subtext }
                            Txt {
                                anchors.verticalCenter: parent.verticalCenter
                                width: sinkRow.width - 40
                                text: sinkRow.modelData.nickname || sinkRow.modelData.description || sinkRow.modelData.name
                                font.pixelSize: 12
                                color: sinkRow.on ? Theme.primaryText : Theme.text
                            }
                        }
                        MouseArea {
                            id: sm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Pipewire.preferredDefaultAudioSink = sinkRow.modelData; audioMenu.visible = false; }
                        }
                    }
                }
            }
        }
    }

    // right-click Bluetooth: paired / connected devices; click one to connect or disconnect
    Rectangle {
        id: btMenu
        visible: false
        z: 10
        // fade in instead of popping; restarts from 0 every time the menu is shown
        NumberAnimation on opacity { running: btMenu.visible; from: 0; to: 1; duration: Config.animations ? 150 : 0; easing.type: Easing.OutCubic }
        x: 0
        y: 178
        width: parent.width / 2 - 8
        height: Math.min(260, btCol.implicitHeight + 16)
        radius: 18
        color: Theme.island
        border.width: 1
        border.color: Theme.containerHigh
        HoverHandler { onHoveredChanged: if (!hovered) btMenu.visible = false }
        Flickable {
            anchors.fill: parent
            anchors.margins: 8
            contentHeight: btCol.implicitHeight
            clip: true
            Column {
                id: btCol
                width: parent.width
                spacing: 2
                Txt { text: "Devices"; font.pixelSize: 11; color: Theme.subtext; leftPadding: 8; height: 22 }
                Txt {
                    visible: Net.btDevices.length === 0
                    text: Net.btAvailable ? "No paired devices" : "No Bluetooth adapter"
                    color: Theme.subtext; font.pixelSize: 12; leftPadding: 8; height: 30
                }
                Repeater {
                    model: Net.btDevices
                    Rectangle {
                        id: btRow
                        required property var modelData
                        readonly property bool on: modelData.connected
                        width: btCol.width
                        height: 38
                        radius: 12
                        color: on ? Theme.primary : (bm.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0))
                        Behavior on color { CAnim {} }
                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            x: 8
                            spacing: 8
                            Icon { anchors.verticalCenter: parent.verticalCenter; text: btRow.on ? "bluetooth_connected" : "bluetooth"; size: 16; fill: 1; color: btRow.on ? Theme.primaryText : Theme.subtext }
                            Txt {
                                anchors.verticalCenter: parent.verticalCenter
                                width: btRow.width - 40
                                text: btRow.modelData.name + (btRow.modelData.batteryAvailable ? "  ·  " + Math.round(btRow.modelData.battery * 100) + "%" : "")
                                font.pixelSize: 12
                                color: btRow.on ? Theme.primaryText : Theme.text
                            }
                        }
                        MouseArea {
                            id: bm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: btRow.modelData.connected = !btRow.modelData.connected
                        }
                    }
                }
            }
        }
    }
}
