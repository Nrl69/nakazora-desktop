pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs

// The screens as Hyprland sees them, and their brightness: a laptop's own screen through brightnessctl,
// monitors through DDC/CI (ddcutil).
Singleton {
    id: root

    property var monitors: []      // hyprctl monitors -j
    property var ddc: ({})         // screen ("DP-2") -> its i2c bus number
    property var brightness: ({})  // screen -> 0..100, only for screens that can be set

    readonly property string focusedName: Hyprland.focusedMonitor?.name ?? ""
    readonly property real focusedBrightness: (brightness[focusedName] ?? -1) / 100

    function isLaptopScreen(name: string): bool {
        return /^(eDP|LVDS|DSI)-/.test(name);
    }
    function refresh(): void {
        hyprMonitors.running = true;
        backlight.running = true;
        if (Object.keys(ddc).length === 0)
            detect.running = true;
    }

    // brightness keys: the screen in use, one step up (1) or down (-1), with the pop-up
    function step(dir: int): void {
        const name = focusedName;
        if (brightness[name] === undefined) {
            if (!Config.testMode) {
                refresh();
                return;
            }
            store(name, 50);   // a pretend value: a nested session has no real screen
        }
        setBrightness(name, brightness[name] + dir * Config.s.brightnessStep);
        Panels.showOsd("brightness");
    }
    function setBrightness(name: string, value: int): void {
        if (!isFinite(value))
            return;
        // at 0 a laptop's screen is black, and there is no other way to see what to do about it
        const v = Math.max(isLaptopScreen(name) ? 1 : 0, Math.min(100, value));
        store(name, v);
        unsent[name] = v;
        sendTimer.restart();
    }
    function store(name: string, value: int): void {
        const all = Object.assign({}, brightness);
        all[name] = value;
        brightness = all;
    }

    // DDC is slow: only the last value is sent, once the slider rests for a moment
    property var unsent: ({})
    Timer {
        id: sendTimer
        interval: 250
        onTriggered: {
            const values = root.unsent;
            root.unsent = {};
            for (const name in values) {
                if (root.isLaptopScreen(name))
                    Quickshell.execDetached(["brightnessctl", "-q", "-c", "backlight", "set", values[name] + "%"]);
                else if (root.ddc[name] !== undefined)
                    Quickshell.execDetached(["ddcutil", "--bus", String(root.ddc[name]), "--noverify", "setvcp", "10", String(values[name])]);
            }
        }
    }

    // looked up at start, so the first press of a brightness key works at once
    Component.onCompleted: if (!Config.testMode) refresh()

    Process {
        id: hyprMonitors
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.monitors = JSON.parse(text);
                } catch (e) {
                    console.warn("Displays: hyprctl monitors:", e);
                }
            }
        }
    }
    Process {
        id: backlight
        command: ["brightnessctl", "-m", "-c", "backlight"]   // "amdgpu_bl1,backlight,120,47%,255"
        stdout: StdioCollector {
            onStreamFinished: {
                const percent = parseInt(text.split("\n")[0].split(",")[3]);
                const screen = Quickshell.screens.find(s => root.isLaptopScreen(s.name));
                if (screen && isFinite(percent))
                    root.store(screen.name, percent);
            }
        }
    }
    Process {
        id: detect
        command: ["ddcutil", "detect", "--brief"]
        stdout: StdioCollector {
            onStreamFinished: {
                const found = {};
                let bus = -1;
                for (const line of text.split("\n")) {
                    const b = line.match(/I2C bus:\s*\/dev\/i2c-(\d+)/);
                    if (b)
                        bus = +b[1];
                    const c = line.match(/DRM connector:\s*card\d+-(\S+)/);
                    if (c && bus >= 0)
                        found[c[1]] = bus;
                }
                root.ddc = found;
                for (const name in found)
                    reader.createObject(root, { name, bus: found[name] });
            }
        }
    }
    Component {
        id: reader
        Process {
            id: read
            property string name
            property int bus
            running: true
            command: ["ddcutil", "--bus", String(bus), "getvcp", "10", "--brief"]
            stdout: StdioCollector {
                onStreamFinished: {
                    // "VCP 10 C 38 100"; anything else means the monitor didn't answer
                    const p = text.trim().split(/\s+/);
                    if (p[0] === "VCP" && isFinite(parseInt(p[3])))
                        root.store(read.name, parseInt(p[3]));
                }
            }
            onExited: destroy()
        }
    }
}
