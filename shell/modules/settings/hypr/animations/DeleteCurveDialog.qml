import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings

// Confirmation before a curve is deleted: set `target`, then open(). Used by AnimationsPage, which it gets as
// `page` to count the users of the curve and delete it.
// Adapted from HyprMod (GPL-3.0).
SDialog {
    id: confirmDel
    required property var page
    property string target: ""
    readonly property int uses: page.usage(target)
    readonly property int ext: page.externalUses(target)
    title: "Delete “" + target + "”?"
    acceptText: "Delete"
    onAccepted: page.deleteCurve(target)
    Txt {
        Layout.fillWidth: true
        text: (confirmDel.uses > 0 ? "Used by " + confirmDel.uses + " animation" + (confirmDel.uses === 1 ? "" : "s") + ". They will use “default” instead."
                                   : "No animation uses it.")
              + (confirmDel.ext > 0 ? " " + confirmDel.ext + " animation" + (confirmDel.ext === 1 ? "" : "s") + " set outside these settings also use it." : "")
        color: Theme.subtext
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
}
