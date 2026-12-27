import QtQuick
import qs.Common
import qs.DCommon.Widgets

// A sidebar row: a tab, a split of several tabs, or a folder.
Item {
    id: root

    required property var panel
    required property var modelData

    readonly property var desk: panel.desk
    readonly property string rowKey: modelData.key
    readonly property bool isFolder: modelData.type === "folder"
    readonly property bool isSplit: modelData.type === "split"
    readonly property bool dragged: panel.dragKeys.includes(rowKey)
    readonly property string drop: panel.dropRow === rowKey && panel.dropContainer === modelData.container ? panel.dropPlace : ""

    height: 36
    opacity: dragged ? 0.4 : 1

    Loader {
        anchors.fill: parent
        anchors.leftMargin: root.modelData.depth * Theme.spacingL
        sourceComponent: root.isFolder ? folder : root.isSplit ? split : single
    }

    Component {
        id: single
        EntryCell {
            panel: root.panel
            entryKey: root.rowKey
        }
    }

    Component {
        id: split
        Rectangle {
            radius: Theme.cornerRadiusM
            color: Theme.withAlpha(Theme.onSurface, 0.05)

            Row {
                id: halves
                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Repeater {
                    model: root.modelData.members
                    delegate: EntryCell {
                        required property string modelData
                        panel: root.panel
                        entryKey: modelData
                        inSplit: true
                        dragKeys: root.modelData.members
                        height: halves.height
                        width: (halves.width - (root.modelData.members.length - 1) * halves.spacing) / root.modelData.members.length
                        radius: Theme.cornerRadiusM - 2
                    }
                }
            }
        }
    }

    Component {
        id: folder
        Item {
            EntryArea {
                panel: root.panel
                entryKey: root.rowKey
            }
            DIcon {
                id: folderIcon
                anchors.left: parent.left
                anchors.leftMargin: Theme.spacingM - 2
                anchors.verticalCenter: parent.verticalCenter
                visible: !root.modelData.folder.icon
                name: root.modelData.folder.collapsed ? "folder" : "folder_open"
                filled: root.modelData.folder.collapsed
                size: 18
                color: Theme.primary
            }
            SpaceIcon {
                anchors.centerIn: folderIcon
                visible: !folderIcon.visible
                icon: root.modelData.folder.icon ?? ""
                size: 18
            }
            RenameField {
                id: rename
                panel: root.panel
                entryKey: root.rowKey
                current: root.modelData.folder.name
                anchors.left: folderIcon.right
                anchors.leftMargin: Theme.spacingS
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                onRenamed: name => root.desk.send("folder", { action: "rename", id: root.rowKey.slice(2), name: name })
            }
            StyledText {
                visible: !rename.visible
                anchors.left: folderIcon.right
                anchors.leftMargin: Theme.spacingS + 2
                anchors.right: count.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.modelData.folder.name
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.pixelSize: Theme.fontSizeSmall + 1
                font.weight: Font.Medium
                color: Theme.onSurface
            }
            StyledText {
                id: count
                visible: root.modelData.folder.collapsed && !rename.visible
                anchors.right: parent.right
                anchors.rightMargin: Theme.spacingM
                anchors.verticalCenter: parent.verticalCenter
                text: root.modelData.count
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
            }
        }
    }

    // Drop feedback: a line between rows, or a frame around the row a drop would join.
    Rectangle {
        visible: root.drop === "before" || root.drop === "after"
        x: root.modelData.depth * Theme.spacingL + Theme.spacingXS
        width: parent.width - x - Theme.spacingXS
        height: 2
        radius: 1
        color: Theme.primary
        y: root.drop === "before" ? -2 : root.height
    }
    Rectangle {
        visible: root.drop === "into"
        anchors.fill: parent
        anchors.leftMargin: root.modelData.depth * Theme.spacingL
        radius: Theme.cornerRadiusM
        color: Theme.withAlpha(Theme.primary, 0.12)
        border.width: 2
        border.color: Theme.primary
    }
}
