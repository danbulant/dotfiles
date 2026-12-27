import QtQuick
import qs.Common
import qs.DCommon.Widgets

// One tab: an application or a site. A split row holds several of these side by side.
Rectangle {
    id: root

    required property var panel
    required property string entryKey
    property bool inSplit: false
    property var dragKeys: [entryKey]

    readonly property var desk: panel.desk
    readonly property var entry: desk.model.entries[entryKey] ?? null
    readonly property real emphasis: desk.emphasis(entryKey) // follows a swipe from one entry to the next
    readonly property bool active: emphasis > 0.5
    readonly property bool selected: desk.selection.includes(entryKey)
    readonly property bool glanced: desk.glance?.key === entryKey

    radius: Theme.cornerRadiusM
    color: selected ? Theme.primaryContainer : Theme.withAlpha(Theme.selectedContainer, Theme.selectedContainer.a * emphasis)
    border.width: glanced ? 1 : 0
    border.color: Theme.primary

    Behavior on color {
        enabled: !root.desk.sliding
        ColorAnimation { duration: Theme.shorterDuration }
    }

    EntryArea {
        id: area
        panel: root.panel
        entryKey: root.entryKey
        dragKeys: root.dragKeys
        radius: root.radius
    }

    EntryIcon {
        id: icon
        anchors.left: parent.left
        anchors.leftMargin: root.inSplit ? Theme.spacingS : Theme.spacingM - 2
        anchors.verticalCenter: parent.verticalCenter
        desk: root.desk
        entry: root.entry
        size: 18
    }

    Rectangle {
        visible: !!root.entry?.attention
        width: 7
        height: 7
        radius: 4
        color: Theme.primary
        anchors.horizontalCenter: icon.right
        anchors.verticalCenter: icon.top
    }

    RenameField {
        id: rename
        panel: root.panel
        entryKey: root.entryKey
        current: root.entry?.title ?? ""
        anchors.left: icon.right
        anchors.leftMargin: Theme.spacingS
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        onRenamed: name => root.desk.send("rename", { id: root.entry.id, name: name })
    }

    StyledText {
        visible: !rename.visible
        anchors.left: icon.right
        anchors.leftMargin: root.inSplit ? Theme.spacingXS + 2 : Theme.spacingS + 2
        anchors.right: trailing.left
        anchors.rightMargin: Theme.spacingXS
        anchors.verticalCenter: parent.verticalCenter
        text: root.entry?.title ?? ""
        textFormat: Text.PlainText
        elide: Text.ElideRight
        maximumLineCount: 1
        wrapMode: Text.NoWrap
        font.pixelSize: Theme.fontSizeSmall + 1
        font.weight: root.active ? Font.Medium : Font.Normal
        color: root.selected ? Theme.onPrimaryContainer : Theme.onSurface
        opacity: root.entry?.unloaded ? 0.6 : 1
    }

    Row {
        id: trailing
        visible: !rename.visible
        anchors.right: parent.right
        anchors.rightMargin: Theme.spacingXS
        anchors.verticalCenter: parent.verticalCenter

        // What is glanced at on top of this one.
        EntryIcon {
            visible: !!entry
            anchors.verticalCenter: parent.verticalCenter
            desk: root.desk
            entry: root.desk.glanceOver(root.entryKey)
            size: 14
        }

        DActionButton {
            visible: !!root.entry?.audible || !!root.entry?.muted
            buttonSize: 24
            iconSize: 16
            iconName: root.entry?.muted ? "volume_off" : "volume_up"
            onClicked: root.desk.send("mute", { ids: [root.entry.id] })
        }

        DActionButton {
            readonly property bool canUnload: !!root.entry?.pinned
            visible: hover.hovered && !root.panel.dragKeys.length && !(canUnload && root.entry?.unloaded)
            buttonSize: 24
            iconSize: 16
            iconName: canUnload ? "remove" : "close"
            onClicked: root.desk.closeKeys([root.entryKey], false)
        }
    }

    HoverHandler {
        id: hover
    }
}
