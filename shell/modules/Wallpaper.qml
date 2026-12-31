pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.components
import qs.services

// The wallpaper while it changes: a window that fades the new picture in over the old one, then goes away.
// At rest services/Desktop.qml's small program shows it instead (two full-screen windows for a still picture would
// cost the shell about 40 MB of memory). When that program can't, this window simply stays.
LazyLoader {
    id: root
    required property ShellScreen modelData
    readonly property string screenName: modelData?.name ?? ""
    readonly property bool ready: Desktop.ready(screenName)   // the program shows the current wallpaper here
    property bool late: false         // nothing to see a while after the start: draw it ourselves meanwhile
    property bool faded: false        // the window shows the current wallpaper completely
    // Qt can't read the current wallpaper: no fade then, the program shows it at once
    readonly property bool unreadable: Desktop.src !== "" && Wallpapers.unreadable === Desktop.src
    onUnreadableChanged: pass()
    // only once this is true may the program change its picture (underneath)
    function pass(): void {
        Desktop.setFaded(screenName, faded || unreadable);
        sync();
    }
    active: false
    function sync(): void {
        if (Desktop.src === "")
            active = false;
        else if (Desktop.broken || late || (!ready && Desktop.shown[screenName]))
            active = true;
        else if (ready && (faded || unreadable))
            active = false;
    }
    onReadyChanged: {
        if (ready)
            late = false;
        sync();
    }
    onFadedChanged: pass()
    onActiveChanged: if (!active) faded = false

    property Connections link: Connections {
        target: Desktop
        function onBrokenChanged(): void { root.sync(); }
        function onSrcChanged(): void { root.sync(); }
    }
    property Timer wait: Timer {
        interval: 1500
        running: Desktop.src !== "" && !Desktop.shown[root.screenName] && !root.late
        onTriggered: {
            root.late = true;
            root.sync();
        }
    }

    PanelWindow {
        id: win
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        // above the program's picture (it was there first), below the desktop widgets
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "island-wallpaper"
        // a picture that can't be read: the program still shows the previous one behind this
        color: Desktop.broken && !Desktop.shown[root.screenName] ? "black" : "transparent"

        property Wall current: null
        readonly property string src: Wallpapers.url(Desktop.src)
        onSrcChanged: {
            root.faded = false;
            const next = current === a ? b : a;
            if (next.source === src && next.loaded)
                current = next;   // changed back while it was still fading out: nothing loads again, so show it here
            else
                next.source = src;
        }

        // A picture larger than the screen is decoded just large enough to cover it, a smaller one at its own size
        // (Image.PreserveAspectCrop would enlarge it in memory first). Which side has to fit depends on the
        // picture's shape, so that is read first, from a tiny copy.
        component Wall: Item {
            id: wall
            property string source: ""
            readonly property real shape: probe.implicitHeight > 0 ? probe.implicitWidth / probe.implicitHeight : 0
            readonly property bool wide: shape > width / height
            readonly property bool loaded: picture.status === Image.Ready
            function check(status: int): void {
                if (status === Image.Error && source === win.src)
                    Wallpapers.unreadable = Desktop.src;
            }
            anchors.fill: parent
            clip: true
            opacity: win.current === this ? 1 : 0
            Behavior on opacity { Anim { spring: false; ms: 450 } }
            // the old picture: once it has faded out, let go of it (otherwise it stays decoded in memory)
            onOpacityChanged: {
                if (opacity === 0 && win.current !== this && source !== "")
                    source = "";
                root.faded = win.current !== null && win.current.opacity === 1 && win.current.source === win.src;
            }
            Image {
                id: probe
                visible: false
                source: wall.source
                sourceSize.height: 128
                asynchronous: true
                cache: false
                onStatusChanged: wall.check(status)
            }
            Image {
                id: picture
                // the exact shape (the tiny copy's is rounded): a full-size picture is then drawn pixel for pixel
                readonly property real exact: implicitHeight > 0 ? implicitWidth / implicitHeight : 1
                anchors.centerIn: parent
                width: exact > wall.width / wall.height ? wall.height * exact : wall.width
                height: exact > wall.width / wall.height ? wall.height : wall.width / exact
                source: probe.status === Image.Ready ? wall.source : ""
                sourceSize: wall.wide ? Qt.size(0, win.screen.height) : Qt.size(win.screen.width, 0)
                asynchronous: true
                cache: true   // one decoded copy for all screens of this size
                onStatusChanged: {
                    wall.check(status);
                    if (status === Image.Ready && wall.source === win.src)
                        win.current = wall;
                }
            }
        }
        Wall { id: a }
        Wall { id: b }

        // a click on the desktop closes whatever panel is open
        MouseArea {
            anchors.fill: parent
            enabled: Panels.open !== ""
            onClicked: Panels.close()
        }
    }
}
