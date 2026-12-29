pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs
import qs.components
import qs.components.settings
import qs.services

// Network panel (click the network icon on the bar). On Ethernet: only the wired card(s) with link speed
// and IPv4 address. On Wi-Fi: an on/off switch and the networks in range; a secured network you haven't
// joined yet asks for its password right in its row.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()

    // same rule as Net.wired/Net.wiredDev, so Island.sizeFor() (which can only read Net) picks the same view;
    // a wired-only PC with the cable disconnected stays on the wired card so it can be connected again
    readonly property bool wiredMode: Net.wired !== null || (Net.wifi === null && Net.wiredDev !== null)
    readonly property var wiredDevices: Net.devices.filter(d => d.type === DeviceType.Wired && d.nmManaged !== false)
    readonly property var wifiDev: Net.wifi
    readonly property var networks: wifiDev?.networks?.values ?? []
    // one row per SSID (several access points of one network show up separately), connected first,
    // then saved ones, then by signal
    readonly property var shownNetworks: {
        const best = {};
        for (const n of networks) {
            if (!n.name)
                continue;
            const b = best[n.name];
            if (!b || (n.connected !== b.connected ? n.connected : n.signalStrength > b.signalStrength))
                best[n.name] = n;
        }
        return Object.values(best).sort((a, b) => (b.connected - a.connected) || (b.known - a.known) || (b.signalStrength - a.signalStrength));
    }
    property var pskFor: null        // the network whose password field is open
    property var failures: ({})      // SSID -> why the last attempt failed

    // scan only while the Wi-Fi list is showing: scanning keeps the radio busy and costs battery
    readonly property var scanTarget: wiredMode ? null : wifiDev
    property var scanDev: null
    function setScan(dev: var): void {
        if (scanDev && scanDev !== dev)
            scanDev.scannerEnabled = false;
        scanDev = dev;
        if (dev)
            dev.scannerEnabled = true;
    }
    onScanTargetChanged: setScan(scanTarget)
    Component.onCompleted: setScan(scanTarget)
    Component.onDestruction: {
        if (scanDev)
            scanDev.scannerEnabled = false;
    }

    function securityKind(n: var): string {
        switch (n.security) {
        case WifiSecurityType.Open:
        case WifiSecurityType.Owe:
            return "open";
        case WifiSecurityType.Sae:
        case WifiSecurityType.Wpa2Psk:
        case WifiSecurityType.WpaPsk:
        case WifiSecurityType.StaticWep:
            return "psk";
        case WifiSecurityType.Unknown:
            return "unknown";
        default:
            return "enterprise";   // 802.1X / EAP: needs a username + certificate, not a single password
        }
    }
    function signalIcon(s: real): string {
        return s < 0.3 ? "wifi_1_bar" : s < 0.55 ? "wifi_2_bar" : s < 0.8 ? "wifi_3_bar" : "wifi";
    }
    function setFailure(name: string, msg: string): void {
        const f = Object.assign({}, failures);
        if (msg)
            f[name] = msg;
        else
            delete f[name];
        failures = f;
    }
    function activate(n: var): void {
        if (n.stateChanging)
            return;
        setFailure(n.name, "");
        const kind = securityKind(n);
        if (n.connected) {
            n.disconnect();
        } else if (n.known || kind === "open" || kind === "unknown") {
            // "unknown" security: let NetworkManager decide; if it needs a password it fails with
            // NoSecrets and the field opens (handleFailure below)
            pskFor = null;
            n.connect();
        } else if (kind === "enterprise") {
            setFailure(n.name, "Needs an enterprise login (not supported here)");
        } else {
            pskFor = pskFor === n ? null : n;
        }
    }
    function submitPsk(n: var, psk: string): bool {
        // WPA passphrases are 8–63 characters; NetworkManager would reject a shorter one only after a timeout
        if (n.security !== WifiSecurityType.StaticWep && psk.length < 8) {
            setFailure(n.name, "The password must be at least 8 characters");
            return false;
        }
        setFailure(n.name, "");
        pskFor = null;
        n.connectWithPsk(psk);
        root.forceActiveFocus();
        return true;
    }
    function handleFailure(n: var, reason: int): void {
        const msgs = {
            [ConnectionFailReason.NoSecrets]: "Password needed",
            [ConnectionFailReason.WifiAuthTimeout]: "Wrong password, or the network didn't answer",
            [ConnectionFailReason.WifiClientFailed]: "Couldn't connect",
            [ConnectionFailReason.WifiClientDisconnected]: "Disconnected while connecting",
            [ConnectionFailReason.WifiNetworkLost]: "Network out of range"
        };
        setFailure(n.name, msgs[reason] ?? "Couldn't connect");
        const kind = securityKind(n);
        if ((reason === ConnectionFailReason.NoSecrets || reason === ConnectionFailReason.WifiAuthTimeout) && (kind === "psk" || kind === "unknown"))
            pskFor = n;
    }
    // every network, not just the rows on screen (a ListView only creates the visible ones)
    Variants {
        model: root.networks
        Connections {
            required property var modelData
            target: modelData
            function onConnectionFailed(reason) { root.handleFailure(modelData, reason); }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            Txt {
                text: root.wiredMode ? "Ethernet" : root.wifiDev ? "Wi-Fi" : "Network"
                font.pixelSize: 17
                font.weight: Font.DemiBold
                Layout.fillWidth: true
            }
            SSwitch {
                visible: !root.wiredMode && root.wifiDev !== null
                on: Networking.wifiEnabled
                opacity: Networking.wifiHardwareEnabled ? 1 : 0.5
                onToggled: if (Networking.wifiHardwareEnabled) Networking.wifiEnabled = !Networking.wifiEnabled
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Ethernet
            Flickable {
                anchors.fill: parent
                visible: root.wiredMode
                clip: true
                contentHeight: wiredCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                Column {
                    id: wiredCol
                    width: parent.width
                    spacing: 8
                    Repeater {
                        model: root.wiredDevices
                        WiredCard { width: wiredCol.width }
                    }
                }
            }

            // Wi-Fi turned off
            Column {
                anchors.centerIn: parent
                visible: !root.wiredMode && root.wifiDev !== null && !(Networking.wifiEnabled && Networking.wifiHardwareEnabled)
                spacing: 8
                Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "wifi_off"; size: 32; color: Theme.subtext }
                Txt {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Networking.wifiHardwareEnabled ? "Wi-Fi is off" : "Turned off by the hardware switch"
                    color: Theme.subtext
                }
            }

            // Wi-Fi networks
            ListView {
                id: list
                anchors.fill: parent
                visible: !root.wiredMode && root.wifiDev !== null && Networking.wifiEnabled && Networking.wifiHardwareEnabled
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: ScriptModel { values: root.shownNetworks }
                displaced: Transition { Anim { property: "y"; spring: false; ms: 250 } }
                Txt {
                    anchors.centerIn: parent
                    visible: root.shownNetworks.length === 0
                    text: "Searching for networks…"
                    color: Theme.subtext
                }
                delegate: WifiRow { width: list.width }
            }

            Txt {
                anchors.centerIn: parent
                visible: !root.wiredMode && root.wifiDev === null
                text: "No network devices"
                color: Theme.subtext
            }
        }
    }

    // one wired adapter: name, status, link speed, IPv4 address, connect/disconnect
    component WiredCard: Rectangle {
        id: card
        required property var modelData
        readonly property var device: modelData
        readonly property bool busy: device.state === ConnectionState.Connecting || device.state === ConnectionState.Disconnecting || act.running
        property string ip: ""
        property string connName: ""   // NetworkManager's profile name ("Wired connection 1"); Network.name is the interface
        property string error: ""
        height: 140
        radius: 22
        color: Theme.container

        function speedText(): string {
            if (!device.hasLink)
                return "No cable";
            const mbps = device.linkSpeed;
            if (mbps <= 0)
                return "—";
            // one decimal; JS number-to-text already drops a trailing .0: 1000 → "1 Gb/s", 2500 → "2.5 Gb/s"
            return mbps >= 1000 ? Math.round(mbps / 100) / 10 + " Gb/s" : mbps + " Mb/s";
        }
        function statusText(): string {
            switch (device.state) {
            case ConnectionState.Connected: return "Connected";
            case ConnectionState.Connecting: return "Connecting…";
            case ConnectionState.Disconnecting: return "Disconnecting…";
            default: return "Disconnected";
            }
        }
        function refreshIp(): void {
            if (!device.connected) {
                ip = "";
                connName = "";
                return;
            }
            ipProc.running = false;
            ipProc.running = true;
        }
        function toggle(): void {
            if (busy)
                return;
            error = "";
            act.command = ["nmcli", "--wait", "0", "device", device.connected ? "disconnect" : "connect", device.name];
            act.running = true;
        }
        Component.onCompleted: refreshIp()
        Connections {
            target: card.device
            function onConnectedChanged() { card.refreshIp(); }
        }

        // the device's own `address` is its MAC; the IP and the profile name only come from nmcli. Output is
        // the profile name on line 1, then the addresses ("a/24 | b/24"): show the first, without the prefix length
        Process {
            id: ipProc
            command: ["nmcli", "-t", "-g", "GENERAL.CONNECTION,IP4.ADDRESS", "device", "show", card.device.name]
            stdout: StdioCollector {
                onStreamFinished: {
                    const lines = text.split("\n");
                    card.connName = (lines[0] ?? "").trim();
                    card.ip = (lines.slice(1).join("|").split(/\s*\|\s*/).map(s => s.trim()).filter(s => s)[0] ?? "").split("/")[0];
                }
            }
            stderr: StdioCollector {
                onStreamFinished: if (text.trim()) console.warn("Network: nmcli IPv4 lookup for", card.device.name, "failed:", text.trim())
            }
            onExited: code => {
                if (code !== 0)
                    console.warn("Network: nmcli IPv4 lookup for", card.device.name, "exited with code", code);
            }
        }
        // --wait 0: nmcli hands the request to NetworkManager and exits (errors such as an unknown device
        // still fail), so closing the panel never kills it mid-activation; progress shows through device.state
        Process {
            id: act
            stderr: StdioCollector {
                onStreamFinished: {
                    if (!text.trim())
                        return;
                    card.error = text.trim().replace(/^Error:\s*/, "");
                    console.warn("Network: nmcli for", card.device.name, "failed:", text.trim());
                }
            }
            onExited: code => {
                if (code === 0)
                    return;
                if (!card.error)
                    card.error = "nmcli failed (code " + code + ")";
                console.warn("Network: nmcli for", card.device.name, "exited with code", code);
            }
        }

        RowLayout {
            x: 14
            y: 14
            width: parent.width - 28
            height: 56
            spacing: 12
            Rectangle {
                Layout.preferredWidth: 56
                Layout.preferredHeight: 56
                radius: 28
                color: card.device.connected ? Theme.primary : Theme.containerHigh
                Behavior on color { CAnim {} }
                Icon {
                    anchors.centerIn: parent
                    text: "lan"
                    size: 28
                    color: card.device.connected ? Theme.primaryText : Theme.text
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Txt {
                    Layout.fillWidth: true
                    text: card.connName || card.device.network?.name || "Wired connection"
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                }
                Txt {
                    Layout.fillWidth: true
                    text: card.error || (card.device.name + "  ·  " + card.statusText())
                    font.pixelSize: 11
                    color: card.error ? Theme.error : Theme.subtext
                }
            }
            Rectangle {
                Layout.preferredWidth: 104
                Layout.preferredHeight: 34
                radius: 17
                color: card.device.connected ? Theme.containerHigh : Theme.primary
                opacity: card.busy ? 0.5 : 1
                Behavior on color { CAnim {} }
                Txt {
                    anchors.centerIn: parent
                    text: card.device.connected ? "Disconnect" : "Connect"
                    font.weight: Font.DemiBold
                    color: card.device.connected ? Theme.text : Theme.primaryText
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: card.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
                    onClicked: card.toggle()
                }
            }
        }

        RowLayout {
            x: 14
            y: 82
            width: parent.width - 28
            height: 44
            spacing: 8
            Stat { label: "Link speed"; value: card.speedText() }
            Stat { label: "IPv4"; value: card.ip || "—" }
        }
    }

    component Stat: Rectangle {
        id: stat
        property string label
        property string value
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 14
        color: Theme.containerHigh
        Column {
            anchors.verticalCenter: parent.verticalCenter
            x: 12
            width: parent.width - 24
            Txt { width: parent.width; text: stat.label; font.pixelSize: 11; color: Theme.subtext }
            Txt { width: parent.width; text: stat.value; font.pixelSize: 14; font.weight: Font.DemiBold }
        }
    }

    // one Wi-Fi network; opens a password field under itself when it needs one
    component WifiRow: Rectangle {
        id: row
        required property var modelData
        readonly property var net: modelData
        readonly property string kind: root.securityKind(net)
        readonly property bool expanded: root.pskFor === net
        readonly property bool on: net.connected
        readonly property string failure: root.failures[net.name] ?? ""
        readonly property string subtitle: net.stateChanging ? (net.state === ConnectionState.Disconnecting ? "Disconnecting…" : "Connecting…")
            : on ? "Connected" : failure || (net.known ? "Saved" : "")
        height: expanded ? 98 : 50
        radius: 16
        color: on ? Theme.primary : (expanded || hover.containsMouse ? Theme.container : Qt.alpha(Theme.container, 0))
        Behavior on color { CAnim {} }
        Behavior on height { Anim { spring: false; ms: 220 } }
        clip: true
        onExpandedChanged: {
            if (expanded) {
                pass.text = "";
                pass.reveal = false;
                // the field only turns visible once this change has propagated; focusing it now would fail
                Qt.callLater(() => pass.forceActiveFocus());
            }
        }

        MouseArea {
            id: hover
            width: parent.width
            height: 50
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.activate(row.net)
        }
        RowLayout {
            x: 12
            width: parent.width - 24
            height: 50
            spacing: 12
            Icon {
                text: root.signalIcon(row.net.signalStrength)
                size: 20
                color: row.on ? Theme.primaryText : Theme.text
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Txt {
                    Layout.fillWidth: true
                    text: row.net.name
                    font.weight: Font.DemiBold
                    color: row.on ? Theme.primaryText : Theme.text
                }
                Txt {
                    Layout.fillWidth: true
                    visible: row.subtitle !== ""
                    text: row.subtitle
                    font.pixelSize: 11
                    color: row.on ? Qt.alpha(Theme.primaryText, 0.75) : (row.failure && !row.net.stateChanging ? Theme.error : Theme.subtext)
                }
            }
            Icon {
                visible: row.kind === "psk" || row.kind === "enterprise"
                text: "lock"
                size: 14
                color: row.on ? Qt.alpha(Theme.primaryText, 0.75) : Theme.subtext
            }
        }

        Rectangle {
            x: 12
            y: 50
            width: parent.width - 24
            height: 38
            radius: 12
            color: Theme.containerHigh
            visible: row.expanded
            TextInput {
                SoftType {}
                id: pass
                property bool reveal: false
                anchors.left: parent.left
                anchors.right: showHide.left
                anchors.leftMargin: 12
                anchors.rightMargin: 8
                height: parent.height
                verticalAlignment: TextInput.AlignVCenter
                echoMode: reveal ? TextInput.Normal : TextInput.Password
                color: Theme.text
                font.family: Config.s.font
                font.pixelSize: 13
                clip: true
                // the island only keeps the keyboard while something is typing
                onActiveFocusChanged: Panels.typing = activeFocus
                Component.onDestruction: if (activeFocus) Panels.typing = false
                Keys.onReturnPressed: if (root.submitPsk(row.net, text)) text = ""
                Keys.onEnterPressed: if (root.submitPsk(row.net, text)) text = ""
                Keys.onEscapePressed: { root.pskFor = null; root.forceActiveFocus(); }
                Txt {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Password"
                    color: Theme.subtext
                    font.pixelSize: 13
                    visible: !pass.text
                }
            }
            Txt {
                id: showHide
                anchors.right: go.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: pass.reveal ? "Hide" : "Show"
                font.pixelSize: 11
                color: Theme.primary
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { pass.reveal = !pass.reveal; pass.forceActiveFocus(); }
                }
            }
            IconButton {
                id: go
                anchors.right: parent.right
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                icon: "arrow_forward"
                size: 30
                iconSize: 16
                active: true
                onClicked: if (root.submitPsk(row.net, pass.text)) pass.text = ""
            }
        }
    }
}
