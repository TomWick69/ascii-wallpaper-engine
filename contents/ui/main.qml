pragma ComponentBehavior: Bound
import QtQuick
import org.kde.plasma.plasmoid

WallpaperItem {
    id: wallpaper

    // qml6 has no Plasma containment or KConfigPropertyMap.
    property var previewSettings: null
    readonly property var settings: previewSettings ?? configuration

    Loader {
        anchors.fill: parent
        active: !!wallpaper.settings
        sourceComponent: AsciiView {
            config: wallpaper.settings
            paused: !wallpaper.visible || coverage.suspended
            opaque: wallpaper.opacity >= 1
        }
    }

    // The renderer stays usable when the optional task manager is unavailable.
    Loader {
        id: coverage
        readonly property var monitor: item
        readonly property bool suspended: !!monitor?.covered
        anchors.fill: parent
        active: !wallpaper.previewSettings && !!wallpaper.settings?.AutoPause
        source: "WindowCoverage.qml"
        onStatusChanged: {
            if (status === Loader.Error)
                console.warn("ASCII Wallpaper: window tracking unavailable")
        }
    }
}
