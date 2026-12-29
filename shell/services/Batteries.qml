pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs

// Batteries of the computer and of attached devices (mouse, controller, headset…).
// Three sources, merged: UPower, the kernel's power_supply entries, and BlueZ (Net.btDevices). UPower alone
// isn't enough: the battery of some wireless mice is only in /sys/class/power_supply.
// Also warns when the computer's own battery runs low (Settings → Power & idle).
Singleton {
    id: root

    // [{ id, name, kind, percent, charging, full, source }], sorted by name so rows don't jump around
    readonly property var devices: merge(upowerDevices, sysfsDevices, btDevices)
    readonly property bool any: devices.length > 0
    // devices without a reading yet (percent -1) don't count
    readonly property int lowest: devices.some(d => d.percent >= 0) ? Math.min(...devices.filter(d => d.percent >= 0).map(d => d.percent)) : -1

    // ── low battery warning ──
    // the computer's own battery, the emptiest one if it has two
    readonly property var own: devices.filter(d => d.kind === "battery" && d.percent >= 0).sort((a, b) => a.percent - b.percent)[0] ?? null
    readonly property var warnAt: Config.s.batteryLow > 0 ? [Config.s.batteryLow, 10, 5] : []
    property int warnedAt: 101      // the lowest level already warned about; 101 = none since it was charged
    onOwnChanged: {
        if (!own || own.charging) {
            warnedAt = 101;
            return;
        }
        const level = Math.min(...warnAt.filter(l => own.percent <= l));
        if (level >= warnedAt)
            return;
        warnedAt = level;
        Notifs.push({
            appName: "Battery", appIcon: "battery-caution", image: "", n: null, urgent: own.percent <= 10,
            summary: own.percent <= 10 ? "Battery almost empty" : "Battery low",
            body: own.percent + " % left. Plug in the charger."
        });
    }

    function iconFor(percent: int, charging: bool): string {
        if (charging)
            return "battery_charging";
        if (percent < 0)
            return "battery_unknown";
        return "battery_" + Math.max(0, Math.min(4, Math.round(percent / 25)));
    }

    // re-read the kernel entries now (the panel's refresh button); UPower and BlueZ update by themselves
    function refresh(): void {
        sysfs.running = true;
    }

    function kindFromName(name: string): string {
        if (/mouse/i.test(name)) return "mouse";
        if (/keyboard|kbd/i.test(name)) return "keyboard";
        if (/controller|gamepad|dualsense|dualshock|xbox|joy/i.test(name)) return "gamepad";
        if (/headset|headphone|buds|earbud/i.test(name)) return "headset";
        return "other";
    }

    function merge(up: var, sys: var, bt: var): var {
        // a HID battery UPower already knows is the same kernel entry: UPower's nativePath is its directory name
        const known = up.map(d => d.path);
        const out = up.concat(sys.filter(d => !known.includes(d.id)));
        // BlueZ reports a headset/controller UPower may list too; no shared key, so match by name
        const names = out.map(d => d.name.toLowerCase());
        return out.concat(bt.filter(d => !names.includes(d.name.toLowerCase())))
            .sort((a, b) => a.name.localeCompare(b.name));
    }

    // UPower: everything except the combined "display device" and AC adapters
    readonly property var upowerDevices: {
        const kinds = {
            [UPowerDeviceType.Mouse]: "mouse",
            [UPowerDeviceType.Keyboard]: "keyboard",
            [UPowerDeviceType.GamingInput]: "gamepad",
            [UPowerDeviceType.Headset]: "headset",
            [UPowerDeviceType.Headphones]: "headset",
            [UPowerDeviceType.Phone]: "phone",
            [UPowerDeviceType.Speakers]: "speaker",
            [UPowerDeviceType.Battery]: "battery"
        };
        const charging = [UPowerDeviceState.Charging, UPowerDeviceState.FullyCharged, UPowerDeviceState.PendingCharge];
        return UPower.devices.values.filter(d => d !== UPower.displayDevice && d.type !== UPowerDeviceType.LinePower && d.isPresent).map(d => {
            const path = d.nativePath.split("/").pop();
            // Quickshell reads UPower's 0-100 Percentage through a PowerPercentage converter (0-1), the same
            // way it turns BlueZ's battery into 0-1; HealthPercentage has no converter and stays 0-100
            const p = d.percentage * 100;
            const name = d.model || UPowerDeviceType.toString(d.type);
            return {
                id: "upower:" + path,
                path: path,
                name: name,
                kind: kinds[d.type] ?? root.kindFromName(name),
                percent: Math.round(p),
                charging: charging.includes(d.state),
                full: d.state === UPowerDeviceState.FullyCharged,
                source: "upower"
            };
        });
    }

    // kernel: peripheral batteries only (scope Device), so a laptop's own battery comes from UPower alone
    property var sysfsDevices: []
    Process {
        id: sysfs
        command: ["sh", "-c", "for d in /sys/class/power_supply/*; do [ \"$(cat \"$d/type\" 2>/dev/null)\" = Battery ] && [ \"$(cat \"$d/scope\" 2>/dev/null)\" = Device ] || continue; printf '%s\\t%s\\t%s\\t%s\\t%s\\n' \"${d##*/}\" \"$(cat \"$d/model_name\" 2>/dev/null)\" \"$(cat \"$d/capacity\" 2>/dev/null)\" \"$(cat \"$d/status\" 2>/dev/null)\" \"$(cat \"$d/voltage_now\" 2>/dev/null)\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const list = [];
                for (const line of text.split("\n")) {
                    const [dir, model, cap, status, volt] = line.split("\t");
                    // some HID batteries only report a level word (capacity_level) or nothing until first use
                    if (!dir || !/^\d+$/.test(cap ?? ""))
                        continue;
                    const name = model || dir;
                    // a sleeping wireless mouse reports capacity 0 and voltage 0: no reading, not an empty battery.
                    // Keep the last one, or list the device without a level until it wakes up.
                    if (volt === "0") {
                        const last = root.sysfsDevices.find(d => d.id === dir && d.percent >= 0);
                        list.push(last ?? { id: dir, name: name, kind: root.kindFromName(name), percent: -1, charging: false, full: false, source: "sysfs" });
                        continue;
                    }
                    list.push({
                        id: dir,
                        name: name,
                        kind: root.kindFromName(name),
                        percent: Math.min(100, +cap),
                        charging: status === "Charging" || status === "Full",
                        full: status === "Full",
                        source: "sysfs"
                    });
                }
                root.sysfsDevices = list;
            }
        }
        onExited: code => {
            if (code !== 0)
                console.warn("Batteries: reading /sys/class/power_supply failed, exit code", code);
        }
    }
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    // BlueZ: connected Bluetooth devices that report a battery
    readonly property var btDevices: Net.btDevices.filter(d => d.connected && d.batteryAvailable).map(d => {
        const icon = d.icon ?? "";
        const name = d.name || d.deviceName || d.address;
        const kind = icon.includes("mouse") ? "mouse"
            : icon.includes("keyboard") ? "keyboard"
            : icon.includes("gaming") ? "gamepad"
            : /headset|headphone/.test(icon) ? "headset"
            : icon.includes("phone") ? "phone"
            : root.kindFromName(name);
        return {
            id: "bt:" + d.address,
            name: name,
            kind: kind,
            percent: Math.round(d.battery * 100),
            charging: false,
            full: false,
            source: "bluetooth"
        };
    })
}
