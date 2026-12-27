import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins

// The address bar as a widget, to be placed anywhere in Dux's bars. Where it is, the bar of its own
// goes away (see inBar in the daemon).
PluginComponent {
    id: root

    readonly property var desk: PluginService.globalVars["unifiedDesktop"]?.daemon ?? null
    readonly property real padding: 2 * (barConfig?.widgetPadding ?? SettingsData.barWidgetPaddingDefault) * widgetThickness / 30

    // Dux gives it less than it wants when the bar gets crowded.
    property real allottedPrimarySize: 0
    readonly property real naturalPrimarySize: (desk?.addressWidth ?? 0) + padding
    readonly property real minimumPrimarySize: Math.min(naturalPrimarySize, 260 + padding)

    horizontalBarPill: desk ? address : null

    Component {
        id: address
        AddressBar {
            desk: root.desk
            screen: root.parentScreen
            size: Math.max(20, root.widgetThickness - 4)
            fieldColor: "transparent" // the pill is one already
            implicitWidth: (root.allottedPrimarySize > 0 ? Math.min(root.allottedPrimarySize, root.naturalPrimarySize) : root.naturalPrimarySize) - root.padding
        }
    }
}
