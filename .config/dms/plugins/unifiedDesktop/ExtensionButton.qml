import QtQuick
import qs.Common
import qs.DCommon.Widgets

// An extension the user pinned to Zen's toolbar. Its popup opens in Zen itself.
Item {
    id: root

    required property var modelData
    property alias tooltipSide: layer.tooltipSide
    signal clicked()

    width: 32
    height: 32
    opacity: modelData.enabled && enabled ? 1 : 0.5

    Image {
        id: image
        anchors.centerIn: parent
        width: 18
        height: 18
        sourceSize: Qt.size(36, 36)
        source: root.modelData.icon ? "file://" + root.modelData.icon : ""
    }
    DIcon {
        anchors.centerIn: parent
        visible: image.status !== Image.Ready
        name: "extension"
        size: 18
        color: Theme.onSurfaceVariant
    }
    Rectangle {
        visible: root.modelData.badge !== ""
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: Math.max(height, badge.implicitWidth + 6)
        height: 13
        radius: height / 2
        color: Theme.secondaryContainer
        StyledText {
            id: badge
            anchors.centerIn: parent
            text: root.modelData.badge
            textFormat: Text.PlainText
            font.pixelSize: 9
            color: Theme.onSurface
        }
    }
    StateLayer {
        id: layer
        stateColor: Theme.onSurface
        cornerRadius: Theme.cornerRadiusM
        disabled: !root.modelData.enabled || !root.enabled
        tooltipText: root.modelData.title
        onClicked: root.clicked()
    }
}
