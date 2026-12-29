import QtQuick
import QtCore

// The file manager window: the browser plus remembering its size.
Window {
    id: win
    width: size.w
    height: size.h
    minimumWidth: 680
    minimumHeight: 440
    visible: true
    color: Theme.bg
    title: browser.windowTitle

    Settings {
        id: size
        category: "window"
        property int w: 1120
        property int h: 700
    }
    onClosing: {
        size.w = width
        size.h = height
        browser.saveSession()
    }

    Browser {
        id: browser
        onCloseRequested: win.close()
    }

    // called when another app (or a second `starfiles ...`) asks for a folder
    function openFromOutside(folder, select) {
        browser.openFromOutside(folder, select)
        // show() on a window that is already up sends a window-state request again. On Hyprland a tiled window then
        // becomes maximized over the window beside it, so it is only called for a hidden window.
        if (!visible) show()
        raise()
        requestActivate()
    }
    // an archive another app opened with Nakazora Files: only the archive's own window comes up
    function openArchiveFromOutside(url) {
        browser.openArchive(url)
    }
    function showPropertiesFor(url) {
        browser.showPropertiesFor(url)
        if (!visible) show()
        raise()
        requestActivate()
    }
}
