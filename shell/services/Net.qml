pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Networking
import Quickshell.Bluetooth

// Network + Bluetooth state for the control centre. Turning Ethernet/Wi-Fi off or on goes through
// NetworkManager (nmcli), Bluetooth through BlueZ.
Singleton {
    id: root
    readonly property var devices: Networking.devices?.values ?? []
    readonly property var wifi: devices.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var wiredDev: devices.find(d => d.type === DeviceType.Wired && d.nmManaged !== false) ?? null
    readonly property var wired: wiredDev?.connected ? wiredDev : null
    readonly property bool online: wired !== null || (wifi?.connected ?? false)
    readonly property var dev: wiredDev ?? wifi
    readonly property string label: wiredDev ? "Ethernet" : (wifi ? "Wi-Fi" : "Network")

    function toggleNetwork(): void {
        if (!dev) return;
        Quickshell.execDetached(["nmcli", "device", dev.connected ? "disconnect" : "connect", dev.name]);
    }

    readonly property var bt: Bluetooth.defaultAdapter
    readonly property bool btAvailable: bt !== null
    readonly property bool btOn: bt?.enabled ?? false
    // paired or connected devices, connected first
    readonly property var btDevices: (bt?.devices?.values ?? []).filter(d => d.paired || d.connected).sort((a, b) => b.connected - a.connected)
    readonly property var btConnected: btDevices.filter(d => d.connected)
}
