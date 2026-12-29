// Small round action on a row, transparent until hovered. Used by OwnRow.qml, ExistingRow.qml and ArgRow.qml.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import qs
import qs.components

IconButton {
    id: ra
    property bool danger: false
    size: 30
    iconSize: 18
    bg: hh.hovered ? Theme.containerHigh : "transparent"
    fg: ra.danger && hh.hovered ? Theme.error : Theme.subtext
    HoverHandler { id: hh }
}
