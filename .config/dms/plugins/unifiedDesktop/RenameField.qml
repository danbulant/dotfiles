import QtQuick
import qs.Common
import qs.DCommon.Widgets

// Takes the place of a name in the sidebar while that is being changed.
DTextField {
    id: root

    required property var panel
    required property string entryKey
    property string current: ""
    signal renamed(string name)

    visible: panel.renaming === entryKey
    height: 30
    font.pixelSize: Theme.fontSizeSmall + 1
    onVisibleChanged: begin()
    Component.onCompleted: begin()
    function begin() {
        if (!visible)
            return;
        text = current;
        forceActiveFocus();
        selectAll();
    }
    onAccepted: {
        if (text.trim() !== current)
            renamed(text.trim());
        panel.renaming = "";
    }
    Keys.onEscapePressed: panel.renaming = ""
}
