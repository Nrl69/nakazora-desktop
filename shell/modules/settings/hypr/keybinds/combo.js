// Key combinations for the Keybinds page (../KeybindsPage.qml and its parts): reading and writing
// "SUPER + Q" text, and naming the keys and modifiers that Qt reports while one is recorded.
// Adapted from HyprMod (GPL-3.0).
.pragma library

// modifier names the 0.56.2 hl.bind parser accepts, with their modmask bits
var modBits = ({ SHIFT: 1, CAPS: 2, CTRL: 4, CONTROL: 4, ALT: 8, MOD1: 8, MOD2: 16, MOD3: 32, SUPER: 64, WIN: 64, LOGO: 64, MOD4: 64, META: 64, MOD5: 128 });
// order used when writing / showing a combination
var modOrder = [
    { name: "SUPER", bit: 64 }, { name: "CTRL", bit: 4 }, { name: "ALT", bit: 8 }, { name: "SHIFT", bit: 1 },
    { name: "CAPS", bit: 2 }, { name: "MOD2", bit: 16 }, { name: "MOD3", bit: 32 }, { name: "MOD5", bit: 128 }
];

// keys that can be picked from a list instead of being recorded
var specialKeys = [
    { value: "mouse:272", label: "Left button (mouse:272)" },
    { value: "mouse:273", label: "Right button (mouse:273)" },
    { value: "mouse:274", label: "Middle button (mouse:274)" },
    { value: "mouse:275", label: "Back button (mouse:275)" },
    { value: "mouse:276", label: "Forward button (mouse:276)" },
    { value: "mouse_up", label: "Scroll up (mouse_up)" },
    { value: "mouse_down", label: "Scroll down (mouse_down)" },
    { value: "mouse_left", label: "Scroll left (mouse_left)" },
    { value: "mouse_right", label: "Scroll right (mouse_right)" },
    { value: "XF86AudioRaiseVolume", label: "Volume up" },
    { value: "XF86AudioLowerVolume", label: "Volume down" },
    { value: "XF86AudioMute", label: "Mute" },
    { value: "XF86AudioMicMute", label: "Microphone mute" },
    { value: "XF86AudioPlay", label: "Play" },
    { value: "XF86AudioPause", label: "Pause" },
    { value: "XF86AudioStop", label: "Stop" },
    { value: "XF86AudioNext", label: "Next track" },
    { value: "XF86AudioPrev", label: "Previous track" },
    { value: "XF86MonBrightnessUp", label: "Screen brightness up" },
    { value: "XF86MonBrightnessDown", label: "Screen brightness down" },
    { value: "XF86KbdBrightnessUp", label: "Keyboard light up" },
    { value: "XF86KbdBrightnessDown", label: "Keyboard light down" },
    { value: "XF86Calculator", label: "Calculator key" },
    { value: "XF86Mail", label: "Mail key" },
    { value: "XF86Search", label: "Search key" },
    { value: "XF86HomePage", label: "Home page key" },
    { value: "XF86Sleep", label: "Sleep key" },
    { value: "XF86PowerOff", label: "Power key" },
    { value: "XF86Eject", label: "Eject key" },
    { value: "XF86TouchpadToggle", label: "Touchpad toggle key" },
    { value: "Print", label: "Print screen (Print)" }
];

// Qt key -> xkb keysym name
var namedKeys = (function () {
    const m = {};
    m[Qt.Key_Escape] = "Escape"; m[Qt.Key_Tab] = "Tab"; m[Qt.Key_Backtab] = "Tab"; m[Qt.Key_Backspace] = "BackSpace";
    m[Qt.Key_Return] = "Return"; m[Qt.Key_Enter] = "KP_Enter"; m[Qt.Key_Insert] = "Insert"; m[Qt.Key_Delete] = "Delete";
    m[Qt.Key_Pause] = "Pause"; m[Qt.Key_Print] = "Print"; m[Qt.Key_SysReq] = "Sys_Req"; m[Qt.Key_Home] = "Home";
    m[Qt.Key_End] = "End"; m[Qt.Key_Left] = "Left"; m[Qt.Key_Up] = "Up"; m[Qt.Key_Right] = "Right"; m[Qt.Key_Down] = "Down";
    m[Qt.Key_PageUp] = "Page_Up"; m[Qt.Key_PageDown] = "Page_Down"; m[Qt.Key_CapsLock] = "Caps_Lock";
    m[Qt.Key_NumLock] = "Num_Lock"; m[Qt.Key_ScrollLock] = "Scroll_Lock"; m[Qt.Key_Menu] = "Menu"; m[Qt.Key_Space] = "space";
    for (let i = 0; i < 35; i++)
        m[Qt.Key_F1 + i] = "F" + (i + 1);
    return m;
})();
var keypadKeys = (function () {
    const m = {};
    m[Qt.Key_Plus] = "KP_Add"; m[Qt.Key_Minus] = "KP_Subtract"; m[Qt.Key_Asterisk] = "KP_Multiply";
    m[Qt.Key_Slash] = "KP_Divide"; m[Qt.Key_Period] = "KP_Decimal"; m[Qt.Key_Enter] = "KP_Enter";
    return m;
})();
var mediaKeys = (function () {
    const m = {};
    m[Qt.Key_VolumeUp] = "XF86AudioRaiseVolume"; m[Qt.Key_VolumeDown] = "XF86AudioLowerVolume"; m[Qt.Key_VolumeMute] = "XF86AudioMute";
    m[Qt.Key_MicMute] = "XF86AudioMicMute"; m[Qt.Key_MediaPlay] = "XF86AudioPlay"; m[Qt.Key_MediaPause] = "XF86AudioPause";
    m[Qt.Key_MediaStop] = "XF86AudioStop"; m[Qt.Key_MediaNext] = "XF86AudioNext"; m[Qt.Key_MediaPrevious] = "XF86AudioPrev";
    m[Qt.Key_MonBrightnessUp] = "XF86MonBrightnessUp"; m[Qt.Key_MonBrightnessDown] = "XF86MonBrightnessDown";
    m[Qt.Key_KeyboardBrightnessUp] = "XF86KbdBrightnessUp"; m[Qt.Key_KeyboardBrightnessDown] = "XF86KbdBrightnessDown";
    m[Qt.Key_Calculator] = "XF86Calculator"; m[Qt.Key_LaunchMail] = "XF86Mail"; m[Qt.Key_Search] = "XF86Search";
    m[Qt.Key_HomePage] = "XF86HomePage"; m[Qt.Key_Sleep] = "XF86Sleep"; m[Qt.Key_PowerOff] = "XF86PowerOff";
    m[Qt.Key_Eject] = "XF86Eject"; m[Qt.Key_TouchpadToggle] = "XF86TouchpadToggle";
    return m;
})();
// US layout: xkb keycode -> base keysym (Hyprland matches the first layout's base level)
var usKeys = (function () {
    const m = {};
    const digits = "1234567890";
    for (let i = 0; i < 10; i++) m[10 + i] = digits[i];
    m[20] = "minus"; m[21] = "equal";
    "QWERTYUIOP".split("").forEach((c, i) => m[24 + i] = c);
    m[34] = "bracketleft"; m[35] = "bracketright";
    "ASDFGHJKL".split("").forEach((c, i) => m[38 + i] = c);
    m[47] = "semicolon"; m[48] = "apostrophe"; m[49] = "grave"; m[51] = "backslash";
    "ZXCVBNM".split("").forEach((c, i) => m[52 + i] = c);
    m[59] = "comma"; m[60] = "period"; m[61] = "slash"; m[94] = "less";
    return m;
})();

function lc(v) {
    return String(v ?? "").toLowerCase();
}

// keys text: "SUPER + SHIFT + Q" -> { mask, key, rest, ok }
function parseKeys(s) {
    const toks = String(s ?? "").split("+").map(t => t.trim()).filter(t => t !== "");
    let mask = 0;
    const rest = [];
    for (const t of toks) {
        const b = modBits[t.toUpperCase()];
        if (b !== undefined)
            mask |= b;
        else
            rest.push(t);
    }
    return { mask: mask, key: rest.length === 1 ? rest[0] : "", rest: rest, ok: rest.length === 1 };
}
function modNames(mask) {
    return modOrder.filter(m => (mask & m.bit) !== 0).map(m => m.name);
}
function joinKeys(mask, key) {
    return modNames(mask).concat(key ? [key] : []).join(" + ");
}
function normKeys(s) {
    const p = parseKeys(s);
    return p.ok ? joinKeys(p.mask, p.key) : String(s ?? "").trim();
}
function comboId(mask, key, submap) {
    return mask + "|" + lc(key) + "|" + (submap ?? "");
}
function comboOf(keys, submap) {
    const p = parseKeys(keys);
    return p.ok ? comboId(p.mask, p.key, submap) : "";
}
function fmtKey(k) {
    if (lc(k) === "catchall")
        return "Any key (catchall)";
    return k.length === 1 ? k.toUpperCase() : k;
}
function fmtKeys(s) {
    const p = parseKeys(s);
    if (!p.ok)
        return String(s ?? "").trim() || "(no keys)";
    return modNames(p.mask).concat([fmtKey(p.key)]).join(" + ");
}
function liveKey(l) {
    if (l.key)
        return String(l.key);
    if (l.catch_all)
        return "catchall";
    return l.keycode ? "code:" + l.keycode : "";
}

// ── recording ───────────────────────────────────────
function modOfKey(k) {
    if (k === Qt.Key_Super_L || k === Qt.Key_Super_R || k === Qt.Key_Meta) return "SUPER";
    if (k === Qt.Key_Shift) return "SHIFT";
    if (k === Qt.Key_Control) return "CTRL";
    if (k === Qt.Key_Alt) return "ALT";
    if (k === Qt.Key_AltGr) return "MOD5";
    if (k === Qt.Key_Hyper_L || k === Qt.Key_Hyper_R) return "MOD3";
    return "";
}
// modifiers held down: the ones seen as key presses plus the ones Qt reports with an event
function maskNow(held, qm) {
    let m = 0;
    for (const n of Object.keys(held))
        m |= modBits[n] ?? 0;
    if (qm & Qt.ShiftModifier) m |= 1;
    if (qm & Qt.ControlModifier) m |= 4;
    if (qm & Qt.AltModifier) m |= 8;
    if (qm & Qt.MetaModifier) m |= 64;
    return m;
}
// left/right keysym of a modifier from its xkb keycode
function sideName(mod, code) {
    const t = {
        SHIFT: { 50: "Shift_L", 62: "Shift_R" }, CTRL: { 37: "Control_L", 105: "Control_R" },
        ALT: { 64: "Alt_L", 108: "Alt_R" }, SUPER: { 133: "Super_L", 134: "Super_R" }
    };
    return t[mod]?.[code] ?? "";
}
// xkb name of the key in a key event, or "code:N"
function keyName(e, useUsTable) {
    const k = e.key;
    const code = e.nativeScanCode;
    if (e.modifiers & Qt.KeypadModifier) {
        if (k >= Qt.Key_0 && k <= Qt.Key_9)
            return "KP_" + (k - Qt.Key_0);
        if (keypadKeys[k])
            return keypadKeys[k];
        return code > 0 ? "code:" + code : "";
    }
    if (namedKeys[k])
        return namedKeys[k];
    if (mediaKeys[k])
        return mediaKeys[k];
    if (useUsTable) {
        if (usKeys[code])
            return usKeys[code];
    } else if ((k >= Qt.Key_A && k <= Qt.Key_Z) || (k >= Qt.Key_0 && k <= Qt.Key_9)) {
        return String.fromCharCode(k);
    }
    return code > 0 ? "code:" + code : "";
}
