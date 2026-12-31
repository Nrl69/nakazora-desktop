pragma Singleton
import QtQuick
import qs
import Quickshell
import Quickshell.Io

// The pictures of the wallpaper picker: the person's own folder, then the ones that come with Nakazora.
Singleton {
    id: root

    property var list: []   // [{ path, thumb }]
    readonly property string current: Config.s.wallpaper

    function rescan(): void {
        scan.running = true;
    }
    function set(path: string): void {
        Config.s.wallpaper = path;
    }

    Connections {
        target: Config
        function onReadyChanged(): void { root.rescan(); }
    }
    Connections {
        target: Config.s
        function onWallpaperDirChanged(): void {
            watch.running = false;   // starts again on the new folder
            root.rescan();
        }
    }

    // scans again when a picture is added, removed or renamed
    Process {
        id: watch
        running: Config.ready
        // setpriv ends it together with the shell: on its own it only notices when it next has something to write
        command: ["setpriv", "--pdeathsig", "TERM", "inotifywait", "-m", "-q", "-e", "create,delete,moved_to,moved_from,close_write", Config.s.wallpaperDir]
        stdout: SplitParser {
            onRead: settle.restart()
        }
        // it ends when the folder is missing or replaced
        onExited: watchAgain.restart()
    }
    Timer {
        id: settle
        interval: 600   // copying one file fires several events
        onTriggered: root.rescan()
    }
    Timer {
        id: watchAgain
        interval: 10000
        onTriggered: watch.running = true
    }

    Process {
        id: scan
        command: [Quickshell.shellPath("scripts/thumbs.sh"), Quickshell.cachePath("thumbs"), Config.s.wallpaperDir, Quickshell.shellPath("../share/wallpapers")]
        stdout: StdioCollector {
            onStreamFinished: {
                root.list = text.split("\n").filter(line => line).map(line => {
                    const [path, thumb] = line.split("\t");
                    return { path, thumb };
                });
                if (!Config.s.wallpaper && root.list.length)
                    Config.s.wallpaper = root.list[0].path;
            }
        }
        stderr: StdioCollector { onStreamFinished: if (text.trim()) console.warn("Wallpapers:", text.trim().slice(0, 300)) }
    }
}
