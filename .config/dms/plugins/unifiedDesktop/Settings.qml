import QtQuick
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "unifiedDesktop"

    readonly property var saved: SettingsData.pluginSettings[pluginId] ?? {}

    // The usual way tells Dux that the plugin has changed. It then loads every plugin that adds to the
    // launcher again, and this page with it, at each step of a slider. The daemon follows the settings
    // by itself.
    function saveValue(key, value) {
        // Until there is a service the controls hold their defaults, not what is saved.
        if (pluginService && SettingsData.getPluginSetting(pluginId, key, undefined) !== value)
            SettingsData.setPluginSetting(pluginId, key, value);
    }

    StyledText {
        width: parent.width
        text: "Unified Desktop"
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }
    StyledText {
        width: parent.width
        text: "Disabling this plugin turns the whole mode off: Zen gets its own sidebar back, and the key bindings return to what they were."
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }
    SliderSetting {
        settingKey: "sidebarWidth"
        label: "Sidebar width"
        defaultValue: 264
        minimum: 200
        maximum: 420
        unit: "px"
    }
    ToggleSetting {
        settingKey: "topBar"
        label: "Address bar on top"
        description: "Navigation, address or application name, and Zen's extensions above the windows. Off keeps them in the sidebar. To have them inside one of Dux's bars, add the Unified Desktop widget to it; this one goes away then."
        defaultValue: true
    }
    SliderSetting {
        settingKey: "addressWidth"
        label: "Width of the address widget"
        description: "In Dux's bars. It gets narrower by itself when the bar is full."
        defaultValue: 480
        minimum: 260
        maximum: 1200
        unit: "px"
    }
    ToggleSetting {
        settingKey: "slides"
        label: "Slide between tabs"
        description: "Also after a key or a click. Swipes on the touchpad always slide."
        defaultValue: true
    }
    SliderSetting {
        settingKey: "swipeDistance"
        label: "Swipe length"
        description: "How far three fingers move from one tab to the next. Less is faster."
        defaultValue: 300
        minimum: 120
        maximum: 800
        unit: "px"
    }
    ToggleSetting {
        settingKey: "unloadIdle"
        label: "Unload idle sites"
        description: "Hidden sites stop rendering at once. This also drops their page after a while. Sites that play sound, or are in a call, stay."
        defaultValue: Number(root.saved.idleMinutes ?? 20) > 0
    }
    SliderSetting {
        visible: root.saved.unloadIdle ?? Number(root.saved.idleMinutes ?? 20) > 0
        settingKey: "idleMinutes"
        label: "Unload after"
        defaultValue: 20
        minimum: 1
        maximum: 180
        unit: "min"
    }
    ToggleSetting {
        settingKey: "hoverReveal"
        label: "Reveal on hover"
        description: "Show a hidden sidebar while the pointer rests on the left screen edge."
        defaultValue: true
    }
    StringSetting {
        settingKey: "browser"
        label: "Browser command"
        defaultValue: "zen-beta"
        placeholder: "zen-beta"
    }
}
