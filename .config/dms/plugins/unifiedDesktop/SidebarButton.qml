import qs.DCommon.Widgets

// Hides the sidebar or brings it back.
DActionButton {
    required property var desk

    buttonSize: 32
    iconSize: 18
    iconName: desk.shown ? "left_panel_close" : "left_panel_open"
    tooltipText: desk.shown ? "Hide sidebar" : "Show sidebar"
    onClicked: desk.toggleSidebar()
}
