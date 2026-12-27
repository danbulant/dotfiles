import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.Widgets as Dux

// The address bar in a panel of its own.
//
// The panel always spans the screen and only moves what is in it. Were it to take the width the
// sidebar leaves, the compositor would resize it several times on every toggle, after the windows.
PanelWindow {
    id: bar

    required property var desk
    required property real inset // what other bars take at the top of the screen

    readonly property real gap: Math.max(4, SettingsData.getPrimaryBarConfig()?.spacing ?? 4)

    WlrLayershell.namespace: "dms:unified-topbar"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    color: "transparent"
    anchors { left: true; right: true; top: true }
    margins.top: inset
    implicitHeight: desk.topBarHeight
    exclusionMode: ExclusionMode.Ignore
    mask: Region { item: surface }

    Dux.WindowBlur {
        targetWindow: bar
        surfaceColor: surface.color
        blurX: surface.x
        blurY: surface.y
        blurWidth: surface.width
        blurHeight: surface.height
        blurRadius: surface.radius
    }

    Rectangle {
        id: surface
        x: bar.gap + (bar.desk.shown ? bar.desk.sidebarWidth + bar.gap : 0)
        y: bar.gap
        width: parent.width - x - bar.gap
        height: 40
        Behavior on x { WindowMotion { desk: bar.desk } }
        radius: Theme.windowRadius
        color: Theme.floatingSurface
        border.width: 1
        border.color: Theme.outlineVariant

        AddressBar {
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Theme.spacingXS }
            desk: bar.desk
            screen: bar.screen
        }
    }
}
