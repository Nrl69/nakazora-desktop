// Turns the next key press, mouse button or wheel turn into "SUPER + Q" text. Lies over what shows that it is
// listening; used by KeyRecorder.qml and ShortcutRow.qml.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import "combo.js" as Combo

MouseArea {
    id: catcher

    required property bool useUsTable     // name keys by their US position instead of by what Qt reports

    property bool recording: false
    property var held: ({})                     // modifier name -> true while held
    property var modOnly: null                  // { name, code }: last modifier pressed with no key after it
    readonly property string preview: recording ? Combo.modNames(Combo.maskNow(held, 0)).map(m => Combo.modLabels[m] ?? m).join(" + ") : ""

    // release: a modifier on its own, which only counts once it is let go
    // code: nativeScanCode (xkb keycode) of a recorded keyboard key, else 0
    signal recorded(string combo, bool release, int code)
    signal cancelled()

    function start() {
        held = {};
        modOnly = null;
        recording = true;
        forceActiveFocus();
    }
    function stop() {
        recording = false;
        held = {};
        modOnly = null;
    }
    function cancel() {
        if (!recording)
            return;
        stop();
        cancelled();
    }
    function finish(keys, releaseFlag, code) {
        stop();
        recorded(keys, releaseFlag, code);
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
            cancel();
            return;
        }
        const name = Combo.keyName(e, useUsTable);
        if (!name)
            return;
        const code = e.nativeScanCode;
        finish(Combo.joinKeys(mask, name), false, code > 0 ? code : 0);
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
                finish(Combo.joinKeys(Combo.maskNow(held, 0), side), true, 0);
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
            finish(Combo.joinKeys(Combo.maskNow(held, qm), "mouse:" + code), false, 0);
    }
    function capWheel(dy, qm) {
        if (dy !== 0)
            finish(Combo.joinKeys(Combo.maskNow(held, qm), dy > 0 ? "mouse_up" : "mouse_down"), false, 0);
    }

    acceptedButtons: recording ? Qt.AllButtons : Qt.LeftButton
    cursorShape: Qt.PointingHandCursor
    Keys.onPressed: event => catcher.capPress(event)
    Keys.onReleased: event => catcher.capRelease(event)
    onActiveFocusChanged: if (!activeFocus) cancel()
    onPressed: mouse => {
        if (recording)
            capMouse(mouse.button, mouse.modifiers);
        else
            start();
    }
    onWheel: wheel => {
        // Qt turns the wheel sideways while Alt is held
        if (recording)
            capWheel(wheel.angleDelta.y || (wheel.modifiers & Qt.AltModifier ? wheel.angleDelta.x : 0), wheel.modifiers);
        else
            wheel.accepted = false;
    }
}
