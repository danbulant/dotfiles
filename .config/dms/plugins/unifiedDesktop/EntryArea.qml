import QtQuick
import qs.Common
import qs.DCommon.Widgets

// Click, middle click, menu and drag behaviour shared by rows, split halves and essentials.
MouseArea {
    id: root

    required property var panel
    required property string entryKey
    property var dragKeys: [entryKey]
    property real radius: Theme.cornerRadiusM

    property point pressedAt
    property bool dragging: false
    property int heldModifiers: 0

    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    cursorShape: dragging ? Qt.ClosedHandCursor : Qt.ArrowCursor
    preventStealing: true

    onPressed: mouse => {
        pressedAt = Qt.point(mouse.x, mouse.y);
        heldModifiers = panel.desk.takeModifiers();
        if (mouse.button === Qt.LeftButton)
            ripple.trigger(mouse.x, mouse.y, true);
    }
    onPositionChanged: mouse => {
        if (!(pressedButtons & Qt.LeftButton))
            return;
        if (!dragging && Math.hypot(mouse.x - pressedAt.x, mouse.y - pressedAt.y) > 8) {
            dragging = true;
            ripple.release();
            const desk = panel.desk;
            panel.beginDrag(desk.selection.includes(entryKey) ? desk.selection : dragKeys);
        }
        if (dragging)
            panel.dragTo(root, mouse.x, mouse.y);
    }
    onReleased: mouse => {
        ripple.release();
        if (dragging) {
            dragging = false;
            panel.endDrag();
            return;
        }
        if (containsMouse)
            panel.clicked(entryKey, mouse.button, mouse.modifiers | heldModifiers, root, mouse.x, mouse.y);
    }
    onCanceled: {
        ripple.release();
        if (dragging)
            panel.cancelDrag();
        dragging = false;
    }
    onEntered: panel.hoverEntry(entryKey, root)
    onExited: panel.hoverEntry("", root)

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: Theme.withAlpha(Theme.onSurface, root.containsMouse && !root.dragging ? 0.08 : 0)
        Behavior on color {
            ColorAnimation { duration: Theme.shorterDuration }
        }
    }

    DRipple {
        id: ripple
        cornerRadius: root.radius
        rippleColor: Theme.onSurface
    }
}
