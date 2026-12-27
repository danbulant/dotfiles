import QtQuick
import qs.Common
import qs.DCommon.Widgets

// Zen spaces use an emoji, one of Zen's own icons, or nothing.
Item {
    id: root

    property string icon: ""
    property int size: 16
    property bool current: true

    readonly property bool emoji: icon !== "" && !icon.startsWith("zen:")
    readonly property var symbols: ({
        airplane: "flight", american_football: "sports_football", baseball: "sports_baseball", basket: "shopping_basket", bed: "bed",
        bell: "notifications", bookmark: "bookmark", book: "book", briefcase: "work", brush: "brush", bug: "bug_report", build: "build",
        cafe: "local_cafe", call: "call", card: "credit_card", chat: "chat", checkbox: "check_box", circle: "circle", cloud: "cloud",
        code: "code", coins: "paid", construct: "construction", cutlery: "restaurant", egg: "egg", extension_puzzle: "extension",
        eye: "visibility", fast_food: "fastfood", fish: "set_meal", flag: "flag", flame: "local_fire_department", flask: "science",
        folder: "folder", game_controller: "sports_esports", globe: "public", globe_1: "public", grid_2x2: "grid_view", grid_3x3: "apps",
        heart: "favorite", ice_cream: "icecream", image: "image", inbox: "inbox", key: "key", layers: "layers", leaf: "eco",
        lightning: "bolt", location: "location_on", lock: "lock", lock_closed: "lock", logo_github: "code", logo_rss: "rss_feed", logo_usd: "attach_money", mail: "mail",
        map: "map", megaphone: "campaign", moon: "bedtime", music: "music_note", navigate: "navigation", nuclear: "warning",
        page: "description", paint: "palette", palette: "palette", paw: "pets", people: "group", pizza: "local_pizza", planet: "public",
        present: "redeem", rocket: "rocket_launch", school: "school", shapes: "category", shirt: "apparel", skull: "skull",
        square: "square", squares: "select_all", star: "star", star_1: "star", stats_chart: "bar_chart", sun: "light_mode",
        tada: "celebration", terminal: "terminal", ticket: "confirmation_number", time: "schedule", trash: "delete", triangle: "change_history",
        video: "movie", volume_high: "volume_up", wallet: "wallet", warning: "warning", water: "water_drop", weight: "fitness_center"
    })

    implicitWidth: size
    implicitHeight: size

    StyledText {
        anchors.centerIn: parent
        visible: root.emoji
        text: root.icon
        font.pixelSize: root.size
        opacity: root.current ? 1 : 0.7
    }
    DIcon {
        anchors.centerIn: parent
        visible: !root.emoji
        name: root.icon ? (root.symbols[root.icon.slice(4).replace(/-/g, "_")] ?? "workspaces") : "circle"
        filled: root.current
        size: root.icon ? root.size : root.size * 0.6
        color: root.current ? Theme.primary : Theme.onSurfaceVariant
    }
}
