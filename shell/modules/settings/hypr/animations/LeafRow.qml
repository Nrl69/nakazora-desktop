pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "tree.js" as Tree

// One leaf of the animation tree: header (label, effective values, switch) and its controls when open. Used by
// AnimationsPage, passed in as `page`, which holds the effective values and the open row and makes the edits.
// Adapted from HyprMod (GPL-3.0).
Item {
    id: lr
    required property var page
    required property var modelData
    readonly property string leaf: modelData.leaf
    readonly property int depth: modelData.depth
    readonly property int indent: 14 + depth * 18
    readonly property var entry: page.entryOf(leaf)
    readonly property bool has: entry !== null
    readonly property var f: page.effective(leaf)
    readonly property var bases: Tree.stylesOf(leaf)
    readonly property var styleOptions: [{ value: "", label: "Default" }].concat(bases.map(b => ({ value: b, label: b })))
    readonly property string base: f.style.split(" ")[0]
    readonly property string param: {
        const i = f.style.indexOf(" ");
        return i >= 0 ? f.style.slice(i + 1).trim() : "";
    }
    readonly property string pk: Tree.paramKind(leaf, base)
    readonly property bool open: page.openLeaf === leaf
    property bool built: false
    onOpenChanged: if (open) built = true
    readonly property string subLine: {
        const v = !f.enabled ? "Off"
                : [f.speed.toFixed(1) + " ds", f.curve + (f.spring ? " (spring)" : ""), bases.length && f.style ? f.style : ""].filter(s => s !== "").join(" · ");
        if (has) return v;
        if (f.src === "default") return leaf === "global" ? "Hyprland default" : "Inherits from Hyprland default";
        return (f.from === leaf ? "Set in the config" : "Inherits from " + Tree.labelOf(f.from)) + " · " + v;
    }

    Layout.fillWidth: true
    implicitHeight: head.height + (open ? body.implicitHeight + 14 : 0)
    clip: true
    Behavior on implicitHeight { Anim { spring: false } }

    // tree guide lines
    Repeater {
        model: lr.depth
        Rectangle {
            required property int index
            x: 19 + index * 18
            width: 1
            height: lr.height
            color: Qt.alpha(Theme.text, 0.12)
        }
    }

    Item {
        id: head
        width: lr.width
        height: Math.max(54, labCol.implicitHeight + 20)
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: lr.page.openLeaf = lr.open ? "" : lr.leaf
        }
        Column {
            id: labCol
            x: lr.indent
            anchors.verticalCenter: parent.verticalCenter
            width: head.width - x - ctl.width - 28
            spacing: 1
            Row {
                spacing: 8
                Txt {
                    id: nameT
                    anchors.verticalCenter: parent.verticalCenter
                    text: lr.modelData.label
                    font.weight: lr.depth === 0 ? Font.Medium : Font.Normal
                }
                Txt {
                    visible: lr.modelData.sub !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, Math.min(implicitWidth, labCol.width - nameT.implicitWidth - 30))
                    text: lr.modelData.sub
                    color: Theme.subtext
                    font.pixelSize: 11
                }
                Rectangle {
                    visible: lr.has
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6; height: 6; radius: 3
                    color: Theme.primary
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        cursorShape: Qt.PointingHandCursor
                        onClicked: lr.page.resetLeaf(lr.leaf)
                    }
                }
            }
            Txt {
                width: parent.width
                text: lr.subLine
                color: Theme.subtext
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            Txt {
                visible: lr.modelData.kind === "ANGLE" && lr.base === "loop"
                width: parent.width
                text: "Loop redraws every frame, even with animations off (more CPU/GPU and battery)."
                color: Theme.error
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
        Row {
            id: ctl
            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            IconButton {
                visible: lr.has
                anchors.verticalCenter: parent.verticalCenter
                icon: "restart_alt"
                size: 30
                iconSize: 18
                onClicked: lr.page.resetLeaf(lr.leaf)
            }
            SSwitch {
                anchors.verticalCenter: parent.verticalCenter
                on: lr.f.enabled
                opacity: lr.has ? 1 : 0.5
                onToggled: lr.page.setLeaf(lr.leaf, { enabled: !lr.f.enabled })
            }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                text: "expand_more"
                size: 20
                color: Theme.subtext
                rotation: lr.open ? 180 : 0
                Behavior on rotation { Anim { spring: false } }
            }
        }
    }

    // controls, made the first time the row opens
    Loader {
        id: body
        x: lr.indent
        y: head.height
        width: lr.width - lr.indent - 14
        active: lr.built
        enabled: lr.open
        sourceComponent: stripC
    }
    Component {
        id: stripC
        Flow {
            spacing: 8
            Item {
                width: speedRow.implicitWidth
                height: 36
                Row {
                    id: speedRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    Txt { anchors.verticalCenter: parent.verticalCenter; text: "Speed"; color: Theme.subtext; font.pixelSize: 12 }
                    SSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 220
                        from: 0.5
                        to: 30
                        step: 0.1
                        unit: "ds"
                        value: lr.f.speed
                        onMoved: v => lr.page.setLeaf(lr.leaf, { speed: v })
                    }
                    Txt {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Math.round(lr.f.speed * 100) + " ms"
                        color: Theme.subtext
                        font.pixelSize: 11
                        font.features: { "tnum": 1 }
                    }
                }
            }
            Item {
                width: curveRow.implicitWidth
                height: 36
                Row {
                    id: curveRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    Txt { anchors.verticalCenter: parent.verticalCenter; text: "Curve"; color: Theme.subtext; font.pixelSize: 12 }
                    Dropdown {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 190
                        options: lr.page.curveOptions
                        current: lr.f.curve
                        placeholder: lr.f.curve
                        onPicked: v => lr.page.pickCurve(lr.leaf, v)
                    }
                }
            }
            Item {
                visible: lr.bases.length > 0
                width: styleRow.implicitWidth
                height: 36
                Row {
                    id: styleRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    Txt { anchors.verticalCenter: parent.verticalCenter; text: "Style"; color: Theme.subtext; font.pixelSize: 12 }
                    Dropdown {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 150
                        options: lr.styleOptions
                        current: lr.base
                        placeholder: lr.f.style || "Default"
                        onPicked: v => {
                            if (lr.has && v === lr.base) return;
                            const keep = v !== "" && lr.pk !== "" && Tree.paramKind(lr.leaf, v) === lr.pk ? lr.param : "";
                            lr.page.setLeaf(lr.leaf, { style: Tree.composeStyle(v, keep) });
                        }
                    }
                    Txt {
                        visible: lr.pk === "pct"
                        anchors.verticalCenter: parent.verticalCenter
                        text: lr.base === "popin" ? "From" : "Distance"
                        color: Theme.subtext
                        font.pixelSize: 12
                    }
                    EditField {
                        id: pctField
                        visible: lr.pk === "pct"
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: 64
                        text: /^\d+%$/.test(lr.param) ? lr.param.slice(0, -1) : lr.param
                        placeholder: "%"
                        onEdited: t => {
                            const s = Tree.stylePct(lr.base, t);
                            if (s !== null && s !== lr.f.style) lr.page.setLeaf(lr.leaf, { style: s });
                        }
                    }
                    Txt {
                        visible: lr.pk === "pct"
                        anchors.verticalCenter: parent.verticalCenter
                        text: "%"
                        color: Theme.subtext
                        font.pixelSize: 12
                    }
                    Txt {
                        visible: lr.pk === "side"
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Side"
                        color: Theme.subtext
                        font.pixelSize: 12
                    }
                    Dropdown {
                        visible: lr.pk === "side"
                        anchors.verticalCenter: parent.verticalCenter
                        width: 120
                        options: Tree.sides
                        current: lr.param
                        placeholder: lr.param || "Auto"
                        onPicked: v => {
                            if (lr.has && v === lr.param) return;
                            lr.page.setLeaf(lr.leaf, { style: Tree.composeStyle(lr.base, v) });
                        }
                    }
                }
            }
            Txt {
                visible: !lr.has
                width: parent.width
                text: "Inherits; any change creates an override"
                color: Theme.subtext
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
    }
}
