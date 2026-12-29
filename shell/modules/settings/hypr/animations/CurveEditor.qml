pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "curves.js" as Curves

// Dialog that makes or edits a bezier curve; begin() fills and opens it. Used by AnimationsPage, which it
// gets as `page` to check names, count outside users of a curve and save.
// Adapted from HyprMod (GPL-3.0).
SDialog {
    id: editor
    required property var page
    property string mode: "new"
    property string origName: ""
    property string nameText: ""
    property real x1: 0.25
    property real y1: 0.1
    property real x2: 0.25
    property real y2: 1
    readonly property string problem: page.curveNameProblem(nameText, mode === "edit" ? origName : "")
    readonly property int extUses: mode === "edit" && nameText !== origName ? page.externalUses(origName) : 0
    title: mode === "new" ? "New curve" : "Edit curve"
    acceptText: "Save"
    canAccept: problem === ""

    function begin(m, orig, name, p) {
        mode = m;
        origName = orig;
        nameText = name;
        x1 = p[0];
        y1 = p[1];
        x2 = p[2];
        y2 = p[3];
        fName.sync();
        fX1.sync();
        fY1.sync();
        fX2.sync();
        fY2.sync();
        open();
        preview.replay();
    }
    function setPts(p) {
        x1 = Curves.r3(Curves.clamp(p[0], 0, 1));
        y1 = Curves.r3(p[1]);
        x2 = Curves.r3(Curves.clamp(p[2], 0, 1));
        y2 = Curves.r3(p[3]);
        preview.replay();
    }
    function setPoint(which, bx, by) {
        if (which === 1) {
            x1 = bx;
            y1 = by;
        } else {
            x2 = bx;
            y2 = by;
        }
    }
    // field i: 0 = P1 X, 1 = P1 Y, 2 = P2 X, 3 = P2 Y
    function setField(i, t) {
        const s = String(t).trim();
        const v = Number(s);
        if (s === "" || isNaN(v)) return;
        const p = [x1, y1, x2, y2];
        p[i] = Curves.r3(i % 2 === 0 ? Curves.clamp(v, 0, 1) : Curves.clamp(v, -1, 2));
        setPts(p);
    }
    onAccepted: {
        // take what is typed in a field that still has focus
        fX1.commit();
        fY1.commit();
        fX2.commit();
        fY2.commit();
        page.saveCurve(mode, origName, nameText, [x1, y1, x2, y2]);
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 18
        ColumnLayout {
            Layout.alignment: Qt.AlignTop
            spacing: 6
            CurveCanvas {
                id: canvas
                Layout.preferredWidth: 240
                Layout.preferredHeight: 240
                x1: editor.x1
                y1: editor.y1
                x2: editor.x2
                y2: editor.y2
                onPointMoved: (which, bx, by) => editor.setPoint(which, bx, by)
                onDragEnded: preview.replay()
            }
            Txt {
                Layout.alignment: Qt.AlignHCenter
                text: "Drag the two points"
                color: Theme.subtext
                font.pixelSize: 11
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 8
            Txt { text: "Name"; color: Theme.subtext; font.pixelSize: 11 }
            EditField {
                id: fName
                Layout.fillWidth: true
                mono: true
                text: editor.nameText
                onTyping: t => editor.nameText = t
                onEdited: t => editor.nameText = t
            }
            Txt {
                visible: text !== ""
                Layout.fillWidth: true
                text: editor.problem !== "" ? editor.problem
                      : (editor.extUses > 0 ? editor.extUses + " animation" + (editor.extUses === 1 ? "" : "s") + " set outside these settings use “" + editor.origName + "” and will keep that name." : "")
                color: Theme.error
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            GridLayout {
                columns: 4
                columnSpacing: 8
                rowSpacing: 6
                Txt { text: "P1 X"; color: Theme.subtext; font.pixelSize: 12 }
                EditField { id: fX1; implicitWidth: 70; mono: true; text: Curves.num(editor.x1); onEdited: t => editor.setField(0, t) }
                Txt { text: "P1 Y"; color: Theme.subtext; font.pixelSize: 12 }
                EditField { id: fY1; implicitWidth: 70; mono: true; text: Curves.num(editor.y1); onEdited: t => editor.setField(1, t) }
                Txt { text: "P2 X"; color: Theme.subtext; font.pixelSize: 12 }
                EditField { id: fX2; implicitWidth: 70; mono: true; text: Curves.num(editor.x2); onEdited: t => editor.setField(2, t) }
                Txt { text: "P2 Y"; color: Theme.subtext; font.pixelSize: 12 }
                EditField { id: fY2; implicitWidth: 70; mono: true; text: Curves.num(editor.y2); onEdited: t => editor.setField(3, t) }
            }
            Txt { text: "Presets"; color: Theme.subtext; font.pixelSize: 11 }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: Curves.presets
                    SButton {
                        id: pb
                        required property var modelData
                        implicitHeight: 30
                        text: pb.modelData.label
                        onClicked: editor.setPts(pb.modelData.p)
                    }
                }
            }
            EasePreview {
                id: preview
                Layout.fillWidth: true
                Layout.topMargin: 4
                x1: editor.x1
                y1: editor.y1
                x2: editor.x2
                y2: editor.y2
                playing: editor.visible
            }
        }
    }
}
