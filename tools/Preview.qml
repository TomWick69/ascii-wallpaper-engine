import QtQuick

Window {
    id: window
    title: "ASCII Wallpaper"
    visible: true
    width: 1104
    height: 624
    color: "#070914"
    readonly property var options: JSON.parse(Qt.application.arguments.slice(-1)[0])

    Loader {
        id: wallpaper
        anchors.fill: parent
        Component.onCompleted: setSource("../contents/ui/main.qml", { previewSettings: window.options.settings })
        onStatusChanged: {
            if (status === Loader.Error)
                Qt.exit(1)
        }
    }

    Timer {
        running: !!window.options.capture
        interval: window.options.delay
        onTriggered: {
            if (!wallpaper.grabToImage(result => Qt.exit(result.saveToFile(window.options.capture) ? 0 : 1)))
                Qt.exit(1)
        }
    }

    Shortcut { sequence: "Esc"; onActivated: Qt.quit() }
}
