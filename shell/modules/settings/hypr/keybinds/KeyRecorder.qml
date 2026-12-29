// The "press the keys" box of the shortcut editor (BindEditor.qml) with its Record button: turns key
// presses, mouse buttons and the wheel into "SUPER + Q" text and reports it through `recorded`.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "combo.js" as Combo

RowLayout {
    id: recorder
    Layout.fillWidth: true
    Layout.leftMargin: 10
    Layout.rightMargin: 10
    Layout.topMargin: 4
    Layout.bottomMargin: 4
    spacing: 8

    required property string keysText     // the combination as it stands
    required property bool keysOk
    required property bool useUsTable     // name keys by their US position instead of by what Qt reports

    property bool recording: false
    property var held: ({})                     // modifier name -> true while held
    property var modOnly: null                  // { name, code }: last modifier pressed with no key after it
    readonly property string capPreview: recording ? Combo.modNames(Combo.maskNow(held, 0)).join(" + ") : ""

    signal started()
    // code: nativeScanCode (xkb keycode) of a recorded keyboard key, else 0
    signal recorded(string combo, bool release, int code)

    function startRec() {
        held = {};
        modOnly = null;
        started();
        recording = true;
        capPill.forceActiveFocus();
    }
    function stopRec() {
        recording = false;
        held = {};
        modOnly = null;
    }
    function finishRec(keys, releaseFlag, code) {
        recorded(keys, releaseFlag, code);
        stopRec();
    }
    function capPress(e) {
        if (!recording) {
            e.accepted = false;
            return;
        }
        e.accepted = true;
        if (e.isAutoRepeat)
            return;
        const mod = Combo.modOfKey(e.key);
        if (mod) {
            const h = Object.assign({}, held);
            h[mod] = true;
            held = h;
            modOnly = { name: mod, code: e.nativeScanCode };
            return;
        }
        modOnly = null;
        const mask = Combo.maskNow(held, e.modifiers);
        if (e.key === Qt.Key_Escape && mask === 0) {
            stopRec();
            return;
        }
        const name = Combo.keyName(e, useUsTable);
        if (!name)
            return;
        const code = e.nativeScanCode;
        finishRec(Combo.joinKeys(mask, name), false, code > 0 ? code : 0);
    }
    function capRelease(e) {
        if (!recording) {
            e.accepted = false;
            return;
        }
        e.accepted = true;
        if (e.isAutoRepeat)
            return;
        const mod = Combo.modOfKey(e.key);
        if (!mod)
            return;
        // a modifier pressed and released alone: a modifier-only bind ("SUPER + Super_L"), on release
        if (modOnly && modOnly.name === mod) {
            const side = Combo.sideName(mod, modOnly.code);
            if (side) {
                finishRec(Combo.joinKeys(Combo.maskNow(held, 0), side), true, 0);
                return;
            }
        }
        const h = Object.assign({}, held);
        delete h[mod];
        held = h;
        modOnly = null;
    }
    function capMouse(btn, qm) {
        const code = btn === Qt.LeftButton ? 272 : btn === Qt.RightButton ? 273 : btn === Qt.MiddleButton ? 274
                   : btn === Qt.BackButton ? 275 : btn === Qt.ForwardButton ? 276 : 0;
        if (code)
            finishRec(Combo.joinKeys(Combo.maskNow(held, qm), "mouse:" + code), false, 0);
    }
    function capWheel(dy, qm) {
        if (dy !== 0)
            finishRec(Combo.joinKeys(Combo.maskNow(held, qm), dy > 0 ? "mouse_up" : "mouse_down"), false, 0);
    }

    Rectangle {
        id: capPill
        Layout.fillWidth: true
        implicitHeight: 62
        radius: 18
        color: recorder.recording ? Qt.alpha(Theme.primary, 0.14) : Theme.containerHigh
        border.width: recorder.recording ? 1 : 0
        border.color: Theme.primary
        activeFocusOnTab: false
        Behavior on color { CAnim {} }
        Keys.onPressed: event => recorder.capPress(event)
        Keys.onReleased: event => recorder.capRelease(event)
        onActiveFocusChanged: {
            if (!capPill.activeFocus && recorder.recording)
                recorder.stopRec();
        }
        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Txt {
                width: parent.width
                text: recorder.recording ? (recorder.capPreview ? recorder.capPreview + " + …" : "Press the keys…")
                                                 : (recorder.keysText.trim() ? Combo.fmtKeys(recorder.keysText) : "Not set")
                font.family: Config.s.monoFont
                font.pixelSize: 16
                font.weight: Font.DemiBold
                color: recorder.recording || recorder.keysOk ? Theme.text : Theme.subtext
            }
            Txt {
                width: parent.width
                text: recorder.recording ? "Esc cancels · or click a mouse button / scroll here"
                    : recorder.keysOk ? "Click Record (or here) to record a new one"
                    : recorder.keysText.trim() ? "Not a valid shortcut: it needs exactly one key besides the modifiers"
                    : "Click Record, then press the keys"
                font.pixelSize: 11
                color: Theme.subtext
            }
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            cursorShape: Qt.PointingHandCursor
            onPressed: mouse => {
                if (recorder.recording)
                    recorder.capMouse(mouse.button, mouse.modifiers);
                else if (mouse.button === Qt.LeftButton)
                    recorder.startRec();
            }
            onWheel: wheel => {
                if (recorder.recording)
                    recorder.capWheel(wheel.angleDelta.y, wheel.modifiers);
                else
                    wheel.accepted = false;
            }
        }
    }
    SButton {
        text: recorder.recording ? "Cancel" : "Record"
        icon: recorder.recording ? "close" : "radio_button_checked"
        primary: !recorder.recording
        onClicked: {
            if (recorder.recording)
                recorder.stopRec();
            else
                recorder.startRec();
        }
    }
}
