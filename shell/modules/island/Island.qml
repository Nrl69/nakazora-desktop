pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.SystemTray
import qs
import qs.components
import qs.services

// The dynamic island: one fixed-size, transparent top-centre window per screen.
// Only the island's own rounded rect takes clicks (mask), the rest is click-through.
PanelWindow {
    id: win

    required property ShellScreen modelData
    screen: modelData

    // Taken from Hyprland's monitor list, so it is looked up again whenever that list changes.
    // Hyprland.monitorFor(screen) is a one-off lookup: when a monitor drops out and comes back, the island is
    // rebuilt for the new screen, and if that happens before Hyprland's own "monitor added" event has been
    // read, the lookup finds nothing and never runs again (the workspace highlight then stays on 1 and
    // full-screen handling is dead until the shell restarts).
    readonly property HyprlandMonitor monitor: Hyprland.monitors.values.find(m => m.name === screen?.name) ?? null
    // with one island (Config.singleBar) it always acts as the focused one, so notifications, volume and
    // panels show on it even while you work on another monitor
    readonly property bool focusedScreen: Config.singleBar || Hyprland.focusedMonitor === monitor
    // A real full-screen window (game, video) on this screen makes the resting bar get out of the way (it pops off
    // like turning it off). Hyprland draws the Top layer BEHIND it, and asks the windows it hides for no more
    // pictures, so once hidden this one can't move to the Overlay layer. That's why there is a second island for as
    // long as the full-screen window is (`front`, made in shell.qml): panels, volume/brightness and notifications
    // you get then show in that one. With "Hide for full-screen windows" off there is only one, always on Overlay.
    // Maximized windows (Super+Alt+F) are not full screen and change nothing.
    property bool front: false
    // which of the two shows things now
    readonly property bool mine: front === fsHide
    readonly property bool fsOn: Clients.fullscreenOn(monitor?.activeWorkspace?.id)
    readonly property bool fsHide: Config.s.hideOnFullscreen && fsOn
    readonly property string mode: fsHide ? "off" : Config.s.barMode      // off, notch, island
    // turning the bar on/off: for a moment the target is a small circle in the middle, so it pops in as a
    // circle and then opens to both sides (turning off: closes into a circle, then shrinks away)
    property bool popping: false
    // the resting bar's width; even integer so the resting island (and the notch ears) sit on whole pixels
    readonly property real idleWidth: 2 * Math.ceil(Math.max(Config.s.collapsedWidth, idleSizer.implicitWidth + 2 * Config.s.barHeight * 0.6) / 2)
    property string prevMode: mode
    onModeChanged: {
        if (!front && (mode === "off" || prevMode === "off")) {
            popping = true;
            popTimer.restart();
        }
        prevMode = mode;
    }
    Timer {
        id: popTimer
        interval: Config.animations ? Math.round(Config.s.animSpeed * 0.45) : 0
        onTriggered: win.popping = false
    }
    // 0 = floating island, 1 = attached notch; animated so switching modes morphs.
    // notchT runs LINEARLY and each phase eases itself below (easing notchT and then slicing it would make
    // the slide finish in the first ~25% of the time and the fuse crawl through the remaining ~75%).
    property real notchT: mode === "notch" ? 1 : 0
    Behavior on notchT { NumberAnimation { duration: Config.animations ? Config.s.animSpeed * 2.4 : 0 } }
    // symmetric in-out so the morph looks the same when it runs backwards (notch -> island)
    EasingCurve { id: phaseEase; curve.type: Easing.InOutCubic }
    // two overlapping phases so nothing appears detached and it reads as one motion: first the island
    // slides up to the edge (move), then its top corners square off while the ears grow out of it (fuse).
    readonly property real move: notchT >= 0.6 ? 1 : phaseEase.valueAt(notchT / 0.6)
    // corners: arriving = grow from the moment the bar touches the edge, during the bounce;
    // leaving = shrink back first, before the bar glides away
    readonly property real fuse: mode === "notch"
        ? phaseEase.valueAt(Math.max(0, Math.min(1, (notchT - 0.21) / 0.5)))
        : phaseEase.valueAt(Math.max(0, Math.min(1, (notchT - 0.7) / 0.3)))
    // distance from the screen edge during the island <-> notch switch (px, away from the edge).
    // Arriving ("docking"): a soft spring (damping 0.4) that starts gently, glides in, presses ~25% of the
    // gap past the edge and eases back over ~1/3 s; velocity never jumps. The corners grow during the bounce.
    // Leaving: corners shrink back first, then it glides away from the edge.
    function dockSpring(u: real): real {
        const z = 0.4, w = 9.5, wd = w * Math.sqrt(1 - z * z);
        const p = x => 1 - Math.exp(-z * w * x) * (Math.cos(wd * x) + (z * w / wd) * Math.sin(wd * x));
        return p(u) + (1 - p(1)) * u;   // remove the tiny leftover so it ends exactly at the edge
    }
    readonly property real edgeOffset: {
        const t = notchT, g = Config.s.gap;
        if (mode === "notch")
            return g * (1 - dockSpring(t));
        return t >= 0.7 ? 0 : g * (1 - Math.pow(t / 0.7, 3));
    }
    // the flared sides follow the bar's bounce exactly: they squash when it presses into the edge
    // and stretch as it eases back, staying attached the whole time
    readonly property real dragged: edgeOffset
    readonly property int pad: 40   // room for the shadow

    property bool hovered: false
    // what the pointer rests on in the bar: "zone" (the gap before the clock: the hover card with the
    // clock) or "song" (the song playing: the music card)
    property string hoverKind: "zone"

    // what the island should show, highest priority first
    // a music player's song is on (the music card replaces the hover card for it)
    readonly property bool musicOn: Media.musicLive && Media.music !== null
    readonly property string want: {
        if (!mine)
            return "idle";
        if (!focusedScreen)
            return hovered ? (hoverKind === "song" && musicOn ? "music" : "media") : "idle";
        if (Panels.polkit.isActive)
            return "polkit";
        if (Panels.open !== "" && Panels.open !== "launcher" && Panels.open !== "power")
            return Panels.open;
        if (Panels.osd !== "")
            return "osd";
        if (Notifs.current)
            return "notif";
        if (Panels.musicPeek && Media.music)
            return "music";
        if (hovered && hoverKind === "song" && musicOn)
            return "music";
        if (hovered && Config.s.hoverMedia)
            return "media";
        if (Panels.peek)   // the "Show now playing" shortcut
            return musicOn ? "music" : "media";
        return "idle";
    }
    property string shown: "idle"

    // a new song: the music card opens for a moment (not over a full-screen app, or with Do not disturb)
    Connections {
        target: Media
        function onMusicPeek() {
            if (win.focusedScreen && Config.s.musicPeek && !win.fsOn && !Notifs.quiet)
                Panels.showMusic();
        }
    }
    Binding {
        target: Panels
        property: "musicHover"
        value: win.shown === "music" && islandHover.hovered
        when: win.focusedScreen && win.mine
    }

    // the music card: the whole bar's width (wider with lyrics)
    function musicSize(): size {
        const w = Math.max(idleWidth, Config.s.musicLyrics && (Media.lyrics?.synced ?? false) ? 680 : 520);
        return Qt.size(w, 214);
    }
    function sizeFor(s: string): size {
        switch (s) {
        // the whole bar's width (wider when lyrics come with it)
        case "music": return musicSize();
        case "media": return Media.active ? Qt.size(620, 150) : Qt.size(680, 170);   // nothing playing: reminders, clock, stats
        case "notif": return Qt.size(460, (Notifs.current?.actions?.length ?? 0) > 0 ? 116 : 76);   // + a row of buttons
        case "osd": return Qt.size(320, Config.s.barHeight + 6);
        case "power": return Qt.size(540, 112);
        case "control": return Qt.size(460, 610);
        case "theme": return Qt.size(600, 470);
        case "wallpaper": return Qt.size(1000, 280);
        case "launcher": return Qt.size(560, 450);
        // the media centre is the music card too (MusicContent with `panel`)
        case "player": return musicSize();
        case "polkit": return Qt.size(560, 220);
        case "mixer": return Qt.size(480, 520);
        case "notifs": return Qt.size(460, 560);
        // on Ethernet it only shows the cable's card, so it doesn't need the Wi-Fi list's height
        case "network": return Qt.size(460, Net.wired !== null || (Net.wifi === null && Net.wiredDev !== null) ? 214 : 480);
        case "battery": return Qt.size(420, 360);
        case "tray": {
            // the icons in a row (+ the app name), and the app's menu under them when one is open
            const n = SystemTray.items.values.length;
            const w = Math.max(240, n * 40 + 28);
            // the whole menu (Steam's is 16 rows); only a menu taller than the screen is cut and scrolls
            const menuH = Math.min(Panels.trayMenuH, win.screen.height - 2 * Config.s.gap - 86 - 40);
            return Qt.size(Panels.trayMenuH > 0 ? Math.max(w, 320) : w, 86 + menuH);
        }
        default:
            if (popping)
                return Qt.size(Config.s.barHeight, Config.s.barHeight);   // the circle in the middle
            if (mode === "off")
                return Qt.size(0, 0);   // hidden: shrunk to a point in the middle
            return Qt.size(idleWidth, Config.s.barHeight);
        }
    }
    readonly property size target: sizeFor(want)

    onWantChanged: {
        swap.restart();
        enteredPanel = islandHover.hovered;   // opened by clicking the island = mouse already inside
    }

    anchors.top: true
    implicitWidth: 1000 + pad * 2
    implicitHeight: Math.max(560, tallH) + pad * 2 + Config.s.gap
    // the window keeps one size (resizing a layer surface every frame is costly), except that it grows
    // for a panel taller than 560 (a long tray menu) and shrinks back once the island has shrunk
    property int tallH: 0
    readonly property int needH: Math.ceil(target.height)
    onNeedHChanged: {
        if (needH >= tallH) {
            shrinkWin.stop();
            tallH = needH;
        } else {
            shrinkWin.restart();
        }
    }
    Timer {
        id: shrinkWin
        interval: (Config.animations ? Config.s.animSpeed : 0) + 200
        onTriggered: win.tallH = win.needH
    }
    color: "transparent"
    // from the setting, not `mode`: full screen must not change the reserved space (that would re-lay out
    // the windows behind the full-screen one and make them jump when it ends)
    // -1 also ignores the space the bar reserves. ExclusionMode.Ignore can't do that here: setting a zone resets it.
    exclusiveZone: front ? -1 : Config.s.barMode === "off" ? 0 : Config.s.barHeight + (Config.s.barMode === "notch" ? 0 : Config.s.gap)
    WlrLayershell.namespace: "island"
    WlrLayershell.layer: front || !Config.s.hideOnFullscreen ? WlrLayer.Overlay : WlrLayer.Top
    // The window in front exists only while it shows something: a mapped Overlay surface makes Hyprland block its
    // full-screen fast path ("other overlays": no tearing / direct scanout)
    visible: !front || (mine && (want !== "idle" || island.height > 1))
    WlrLayershell.keyboardFocus: Panels.polkit.isActive || (panelOpen && (grabbing || Panels.typing)) ? WlrKeyboardFocus.Exclusive : (panelOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

    mask: Region {
        item: island
        radius: island.radius
    }

    // Outside clicks are caught by modules/Catcher.qml (a transparent layer that exists only while a panel
    // is open). Keyboard: an Exclusive layer makes Hyprland ignore clicks everywhere
    // else, so the island takes Exclusive only for a moment on open (to get the keys) and while you type
    // (Panels.typing); otherwise OnDemand.
    readonly property bool panelOpen: mine && focusedScreen && Panels.open !== "" && Panels.open !== "launcher" && Panels.open !== "power"
    property bool grabbing: false
    // when the panel opened: while it grows, the pointer can pass over it or the click catcher can appear
    // under the pointer, which is not "leaving" it
    property real openedAt: 0
    onPanelOpenChanged: {
        openedAt = Date.now();
        grabbing = panelOpen;
        if (panelOpen)
            focusTimer.restart();
    }
    Timer {
        id: focusTimer
        interval: 250
        // The request for the keyboard only travels with the next picture. Taking it back before that, on a slow
        // computer, would leave the keys, and Escape, with the window behind; so wait for them, up to two seconds.
        onTriggered: {
            if (win.grabbing && !island.Window.active && Date.now() - win.openedAt < 2000)
                restart();
            else
                win.grabbing = false;
        }
    }
    // publish the island's on-screen rectangle so the catcher can leave it clickable
    readonly property rect screenRect: Qt.rect((screen.width - width) / 2 + island.x, island.y, island.width, island.height)
    // where the island is heading (its size animates towards `target`); measured from the screen's top edge
    // so it doesn't change on every frame of the island ↔ notch slide (edgeOffset)
    readonly property rect targetRect: Qt.rect((screen.width - target.width) / 2, 0, target.width, target.height + Config.s.gap)
    // sent 60 ms after it stops changing, so the whole map isn't copied on every animation frame
    onScreenRectChanged: rectTimer.restart()
    Timer { id: rectTimer; interval: 60; onTriggered: if (win.mine) Panels.setRect("island", win.screen.name, win.screenRect) }
    // ...but a new size is published at once, as the union of where it is and where it's going: the catcher
    // would otherwise learn a grown panel's size only after the animation + 60 ms, and a quick click
    // on a menu row that had just appeared would hit the catcher, which closes the panel
    // (batched in a 0 ms timer: a menu's height arrives in steps: empty, then its entries)
    onTargetRectChanged: unionTimer.restart()
    Timer {
        id: unionTimer
        interval: 0
        onTriggered: {
            if (!win.mine)
                return;
            const a = win.screenRect, b = win.targetRect;
            const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y);
            Panels.setRect("island", win.screen.name, Qt.rect(x, y, Math.max(a.x + a.width, b.x + b.width) - x, Math.max(a.y + a.height, b.y + b.height) - y));
            rectTimer.restart();
        }
    }

    SequentialAnimation {
        id: swap
        NumberAnimation { target: content; property: "opacity"; to: 0; duration: Config.animations ? 80 : 0 }
        ScriptAction { script: win.shown = win.want }
        NumberAnimation { target: content; property: "opacity"; to: 1; duration: Config.animations ? 180 : 0; easing.type: Easing.OutCubic }
    }

    // "Keep awake" from the control centre (one inhibitor is enough, on the first island's screen; with a
    // single island that is not necessarily Quickshell.screens[0])
    // Also on while media plays, the mic is in use (calls) or a game is open (services/AwakeAudio.qml).
    IdleInhibitor {
        window: win
        enabled: !win.front && (Panels.caffeine || AwakeAudio.awake) && win.screen === Config.barScreens[0]
    }

    // transparent copy used only to measure the idle width. It must stay "visible":
    // Qt layouts skip invisible items, so a visible:false copy measures wrong.
    // opacity 0 items are not drawn, so this costs nothing to render.
    IdleContent {
        id: idleSizer
        opacity: 0
        enabled: false
        monitor: win.monitor
        expand: win.barExpand
    }
    // the bar icon showing its value (IdleContent.hoverPart), for the measuring copy above
    property string barExpand: ""

    // shadow only for the floating island, and not under a see-through one (it shows as a ghost)
    RectangularShadow {
        anchors.fill: island
        radius: island.radius
        blur: 24
        spread: 0
        offset.y: 4
        color: Qt.alpha("#000000", Theme.light ? 0.18 : 0.45)
        // fades out during the slide instead of popping (hidden under a see-through island: it shows as a ghost)
        visible: island.height > 1 && win.move < 1 && !Config.transparency
        opacity: 1 - win.move
    }

    // notch "ears": inverse corners that grow as the island docks into the top edge
    Ear {
        r: 14 * win.fuse
        color: island.color
        atRight: false
        // anchored where the island's rounded corner meets the top edge: grows out of the island itself
        x: island.x + island.topLeftRadius - r
        y: 0
        ry: r + win.dragged         // pinned to the screen edge, stretches to reach the bar
        visible: island.height > 1 && r > 0.5
    }
    Ear {
        r: 14 * win.fuse
        color: island.color
        atRight: true
        x: island.x + island.width - island.topRightRadius
        y: 0
        ry: r + win.dragged         // pinned to the screen edge, stretches to reach the bar
        visible: island.height > 1 && r > 0.5
    }
    // once docked, fill the hairline between the screen edge and the bar while it settles a hair below
    Rectangle {
        visible: win.fuse > 0 && island.y > 0
        x: island.x
        width: island.width
        y: 0
        height: island.y + 1
        color: island.color
    }

    Rectangle {
        id: island

        x: (win.width - width) / 2
        // the resting bar grows/shrinks around its own centre (the circle when turning on/off);
        // panels taller than the bar still grow down from the top
        y: win.edgeOffset + (win.want === "idle" ? Math.max(0, (Config.s.barHeight - height) / 2) : 0)
        width: win.target.width
        height: win.target.height
        // the roundness animates, but it is always capped at half the CURRENT height, so a bar that is
        // growing or shrinking is round from its first frame (a capped value that is animated lags and looks square)
        // the resting bar (and the volume pop-up that takes its place) uses its own corner setting;
        // panels keep the shell-wide rounding
        property real baseRadius: win.want === "idle" || win.want === "osd" ? Config.s.barRadius : Config.s.rounding * 1.4
        Behavior on baseRadius { Anim { spring: false } }
        radius: Math.min(baseRadius, height / 2)
        topLeftRadius: radius * (1 - win.fuse)
        topRightRadius: radius * (1 - win.fuse)
        color: Theme.island
        visible: height > 1
        // no clip on the bar itself: Qt clips an item's own drawing to whole pixels, which makes the bar's
        // edge stick and then jump ~0.5 px while it moves. Content is clipped by `contentClip`.

        Behavior on width { Anim {} }
        Behavior on height { Anim {} }
        Behavior on color { CAnim {} }

        HoverHandler {
            id: islandHover
            onHoveredChanged: {
                if (hovered) {
                    // expanding is started only by the zone between the workspaces and the clock
                    // (IdleContent.zoneHovered); here we only keep an open card open
                    hoverOut.stop();
                    leaveClose.stop();
                    win.enteredPanel = win.panelOpen;
                } else {
                    hoverOut.restart();
                    // a panel the mouse has been inside closes when the mouse leaves it
                    if (win.panelOpen && win.enteredPanel && !Panels.typing)
                        leaveClose.restart();
                }
            }
        }

        // (only looks at the press: what is under the pointer still gets it)
        Item {
            anchors.fill: parent
            z: 1
            PointHandler { onActiveChanged: if (active) Panels.clicked() }
        }
        Item {
            id: contentClip
            anchors.fill: parent
            clip: true
            // resting bar: the text fades in as the bar opens to the sides (between ~55% and 90% of its
            // width) and fades out early when it closes; panels are not affected
            opacity: win.want !== "idle" ? 1 : Math.max(0, Math.min(1, (island.width - 0.55 * win.idleWidth) / (0.35 * win.idleWidth)))
            Loader {
                id: content
                // pinned to the top edge the island grows from, so content does not slide while the island
                // resizes; sized for what is SHOWN, so outgoing content keeps its size while it fades out
                // instead of being re-laid-out into the next panel's size
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                width: win.sizeFor(win.shown).width
                height: win.sizeFor(win.shown).height
                focus: true
                sourceComponent: {
                    switch (win.shown) {
                    case "music": return musicC;
                    case "media": return mediaC;
                    case "notif": return notifC;
                    case "osd": return osdC;
                    case "power": return powerC;
                    case "control": return controlC;
                    case "theme": return themeC;
                    case "wallpaper": return wallC;
                    case "launcher": return launcherC;
                    case "player": return playerC;
                    case "polkit": return polkitC;
                    case "tray": return trayC;
                    case "mixer": return mixerC;
                    case "notifs": return notifsC;
                    case "network": return networkC;
                    case "battery": return batteryC;
                    default: return idleC;
                    }
                }
                Keys.onEscapePressed: Panels.close()
            }
        }
    }

    property bool enteredPanel: false
    Timer {
        id: leaveClose
        interval: 350
        onTriggered: if (win.panelOpen && !Panels.typing && !Panels.holdOpen && Date.now() - win.openedAt > 900) Panels.close()
    }
    Timer {
        id: hoverIn
        interval: 180
        onTriggered: win.hovered = true
    }
    Timer {
        id: hoverOut
        interval: 250
        onTriggered: { hoverIn.stop(); win.hovered = false; }
    }

    Component {
        id: idleC
        IdleContent {
            monitor: win.monitor
            live: win.mode !== "off"
            onHoverPartChanged: win.barExpand = hoverPart
            Component.onDestruction: win.barExpand = ""
            onZoneHoveredChanged: {
                if (zoneHovered && Config.s.hoverMedia) {
                    win.hoverKind = "zone";
                    hoverIn.restart();
                } else if (!zoneHovered && !win.hovered) {
                    hoverIn.stop();   // left the zone before the card opened
                }
            }
            // the song in the bar: its music card (always, it's the only way to it)
            onSongHoveredChanged: {
                if (songHovered) {
                    win.hoverKind = "song";
                    hoverIn.restart();
                } else if (!win.hovered) {
                    hoverIn.stop();
                }
            }
        }
    }
    Component { id: musicC; MusicContent {} }
    Component { id: mediaC; MediaContent {} }
    Component { id: notifC; NotifContent {} }
    Component { id: osdC; OsdContent {} }
    Component { id: powerC; PowerContent {} }
    Component { id: controlC; ControlContent {} }
    Component { id: themeC; ThemeContent {} }
    Component { id: wallC; WallpaperContent {} }
    Component { id: launcherC; LauncherContent {} }
    Component { id: playerC; MusicContent { panel: true } }
    Component { id: polkitC; PolkitContent {} }
    Component { id: trayC; TrayContent {} }
    Component { id: mixerC; MixerContent {} }
    Component { id: notifsC; NotifCenterContent {} }
    Component { id: networkC; NetworkContent {} }
    Component { id: batteryC; BatteryContent {} }
}
