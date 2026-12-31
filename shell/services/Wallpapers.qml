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

    readonly property string home: Quickshell.env("HOME")
    readonly property string standard: home + "/Pictures/Wallpapers"
    readonly property string folder: root.folderFrom(Config.s.wallpaperDir)
    // the folder `list` was made from, and whether it could be opened
    property string scanned: ""
    property bool missing: false
    readonly property int own: list.filter(w => w.path.slice(0, w.path.lastIndexOf("/")) === scanned).length
    // what is in the folder, for the person
    readonly property string note: scanned !== folder ? "Looking for pictures…"
        : missing ? "This folder doesn't exist."
        : own === 0 ? "No JPG, PNG or WebP pictures in it."
        : own === 1 ? "1 picture" : own + " pictures"

    // The setting is what somebody typed or pasted: it may start with ~, be in quotes, or name a picture in the folder.
    function folderFrom(text: string): string {
        let path = text.trim().replace(/^(["'])(.*)\1$/, "$2");
        if (path.startsWith("file://")) {
            path = path.slice(7);
            try { path = decodeURIComponent(path); } catch (e) {}   // a % that belongs to the name
        }
        path = path.replace(/^(~|\$HOME|\$\{HOME\})(?=\/|$)/, () => home);
        if (path === "")
            return standard;
        if (!path.startsWith("/"))
            path = home + "/" + path;
        path = path.replace(/\/{2,}/g, "/").replace(/(.)\/$/, "$1");
        return /\.(jpe?g|png|webp)$/i.test(path) ? path.slice(0, path.lastIndexOf("/")) || "/" : path;
    }
    function shorten(path: string): string {
        return path === home || path.startsWith(home + "/") ? "~" + path.slice(home.length) : path;
    }
    // A path as an address for Image. Characters such as # and ? mean something else in an address.
    function url(path: string): string {
        return path ? "file://" + path.split("/").map(encodeURIComponent).join("/") : "";
    }
    // The wallpaper in use for an Image. Qt can't read every picture (WebP needs qt6-imageformats): whoever finds that
    // out sets `unreadable` to its path, and this becomes the small copy made for the picker.
    property string unreadable: ""
    readonly property string shown: root.url(current !== unreadable ? current : list.find(w => w.path === current)?.thumb ?? "")

    function set(path: string): void {
        Config.s.wallpaper = path;
    }
    function rescan(): void {
        if (scan.running) {
            scan.again = true;
            return;
        }
        scan.again = false;
        scan.folder = folder;
        scan.running = true;
    }
    // At the start and whenever the picker opens: a folder that was made or replaced since is found at once. The usual
    // folder is always there, so pictures have a place to go.
    function refresh(): void {
        if (folder === standard)
            make.running = true;
        else
            root.look();
    }
    function look(): void {
        rescan();
        if (!watch.running)
            watch.running = true;
    }

    Component.onCompleted: if (Config.ready) root.refresh()
    Connections {
        target: Config
        function onReadyChanged(): void { root.refresh(); }
    }
    onFolderChanged: {
        if (!Config.ready)
            return;
        rewatch();
        refresh();
    }

    Process {
        id: make
        command: ["mkdir", "-p", root.standard]
        onExited: root.look()
    }

    // scans again when a picture is added, removed or renamed
    Process {
        id: watch
        // setpriv ends it together with the shell: on its own it only notices when it next has something to write
        command: ["setpriv", "--pdeathsig", "TERM", "inotifywait", "-m", "--format", "%e",
            "-e", "create,delete,moved_to,moved_from,close_write,delete_self,move_self", root.folder]
        stdout: SplitParser {
            onRead: event => {
                settle.restart();
                if (event.includes("_SELF"))   // deleted or renamed: it would go on watching the old one
                    root.rewatch();
            }
        }
        // what was copied in before this line was not noticed
        stderr: SplitParser {
            onRead: line => { if (line.startsWith("Watches established")) root.rescan(); }
        }
        // it also ends when there is no such folder
        onExited: watchAgain.restart()
    }
    function rewatch(): void {
        watchAgain.interval = 500;
        if (watch.running)
            watch.running = false;
        else
            watchAgain.restart();
    }
    Timer {
        id: settle
        interval: 600   // copying one file fires several events
        onTriggered: root.rescan()
    }
    Timer {
        id: watchAgain
        interval: 10000
        onTriggered: {
            interval = 10000;
            watch.running = true;
        }
    }

    Process {
        id: scan
        property string folder
        property bool again: false   // something changed meanwhile
        command: [Quickshell.shellPath("scripts/thumbs.sh"), Quickshell.cachePath("thumbs"), folder, Quickshell.shellPath("../share/wallpapers")]
        stdout: StdioCollector { id: found }
        stderr: StdioCollector { id: failed }
        onExited: {
            if (failed.text.trim())
                console.warn("Wallpapers:", failed.text.trim().slice(0, 300));
            const lines = found.text.split("\n").filter(line => line);
            const pictures = lines.filter(line => line !== "missing").map(line => {
                const [path, thumb] = line.split("\t");
                return { path, thumb };
            });
            // a new array resets the picker, so only when something is different
            if (JSON.stringify(pictures) !== JSON.stringify(root.list))
                root.list = pictures;
            root.missing = lines.includes("missing");
            root.scanned = folder;
            if (!Config.s.wallpaper && root.list.length)
                Config.s.wallpaper = root.list[0].path;
            if (again || folder !== root.folder)
                root.rescan();
        }
    }
}
