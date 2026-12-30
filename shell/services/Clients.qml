pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Hyprland's window list (`hyprctl clients -j`), refreshed shortly after window events.
// Used by game mode (tags / class / content type) and to hide the bar and dock for full-screen
// windows. Quickshell's workspace.hasFullscreen is not used for that: it is also true for
// maximized windows, which should keep the bar.
Singleton {
    id: root

    property var list: []
    property bool loaded: false
    // ids of workspaces that have a real full-screen window (fullscreen mode 2; 1 = maximized)
    readonly property var fullscreenWs: [...new Set(list.filter(c => c.mapped && !c.hidden && (c.fullscreen & 2)).map(c => c.workspace?.id))]

    function fullscreenOn(wsId: var): bool {
        return wsId !== undefined && wsId !== null && fullscreenWs.includes(wsId);
    }

    // the screens that have the special workspace (scratchpad) open
    property var special: ({})
    function specialOn(screenName: string): bool {
        return special[screenName] ?? !!Hyprland.monitors.values.find(m => m.name === screenName)?.lastIpcObject?.specialWorkspace?.name;
    }

    function refresh(): void {
        if (proc.running)
            again = true;
        else
            proc.running = true;
    }
    property bool again: false

    // window title changes are not watched: they are frequent and don't change class, tags or fullscreen
    // (not workspacev2: switching workspace doesn't change the windows, the active workspace comes from Quickshell)
    readonly property var watched: ["openwindow", "closewindow", "fullscreen", "movewindowv2", "changefloatingmode", "configreloaded"]
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (root.watched.includes(e.name))
                debounce.restart();
            if (e.name === "activespecial") {       // "special:name,screen", or ",screen" when it closes
                const [name, screen] = e.data.split(",");
                root.special = Object.assign({}, root.special, { [screen]: name !== "" });
            }
        }
    }
    Timer {
        id: debounce
        interval: 60
        onTriggered: root.refresh()
    }

    Process {
        id: proc
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.list = JSON.parse(text);
                    root.loaded = true;
                } catch (e) {
                    console.warn("Clients: bad hyprctl output", e);
                }
            }
        }
        onExited: {
            if (root.again) {
                root.again = false;
                running = true;
            }
        }
    }

    Component.onCompleted: refresh()
}
