pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components
import qs.components.settings

// Gradient editor: up to 4 colour swatches and an angle. Used by EffectRow.qml for a rule's border colour.
// Value format: "rgba(rrggbbaa) rgba(...) 45deg".
// Adapted from HyprMod (GPL-3.0).
Row {
    id: ge
    property string value
    property bool savesOnLeave: false
    signal edited(string text)
    spacing: 6
    readonly property var cols: (value.match(/rgba?\([0-9a-fA-F]{6,8}\)|0x[0-9a-fA-F]{8}/g) ?? [])
    readonly property int angle: parseInt((value.match(/(-?\d+)deg/) ?? [0, 0])[1])
    function hexOf(c: string): string {
        const m = c.match(/([0-9a-fA-F]{6,8})/);
        if (!m) return "#ffffff";
        let h = m[1];
        if (c.startsWith("0x")) h = h.slice(2) + h.slice(0, 2);   // 0xAARRGGBB -> RRGGBBAA
        if (h.length === 6) h += "ff";
        return "#" + h.slice(6, 8) + h.slice(0, 6);                 // Qt wants #AARRGGBB
    }
    function emit(newCols: var, newAngle: int): void {
        edited(newCols.join(" ") + " " + newAngle + "deg");
    }
    Repeater {
        model: ge.cols
        Rectangle {
            id: sw
            required property string modelData
            required property int index
            width: 26; height: 26; radius: 13
            anchors.verticalCenter: parent.verticalCenter
            color: ge.hexOf(modelData)
            border.width: 1; border.color: Theme.containerHigh
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: m => {
                    if (m.button === Qt.RightButton && ge.cols.length > 1) {
                        ge.emit(ge.cols.filter((_, i) => i !== sw.index), ge.angle);
                    } else {
                        geEdit.idx = sw.index;
                        const c = ge.hexOf(sw.modelData);   // #AARRGGBB
                        geEdit.text = c.slice(3) + c.slice(1, 3);
                        geEdit.visible = true;
                    }
                }
            }
        }
    }
    SButton { icon: "add"; visible: ge.cols.length < 4; onClicked: ge.emit([...ge.cols, ge.cols[ge.cols.length - 1] ?? "rgba(ffffffff)"], ge.angle) }
    SField {
        id: geEdit
        property int idx: -1
        visible: false
        width: 110
        placeholder: "rrggbbaa"
        mono: true
        savesOnLeave: ge.savesOnLeave
        onEdited: t => {
            const h = t.replace(/[^0-9a-fA-F]/g, "");
            if (h.length === 6 || h.length === 8) {
                const c = ge.cols.slice();
                c[idx] = "rgba(" + (h.length === 6 ? h + "ff" : h) + ")";
                ge.emit(c, ge.angle);
            }
            visible = false;
        }
    }
    SField { savesOnLeave: ge.savesOnLeave; width: 64; text: ge.angle + "°"; onEdited: t => ge.emit(ge.cols, parseInt(t) || 0) }
}
