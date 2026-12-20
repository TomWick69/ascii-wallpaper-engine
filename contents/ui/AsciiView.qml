import QtQuick
import QtMultimedia
import org.kde.kquickcontrolsaddons as KQuick

Item {
    id: view
    required property var config
    property bool paused: false

    readonly property string path: config.MediaFile
    readonly property bool video: path !== "" && (config.MediaMode === 2 ||
        (config.MediaMode === 0 && /\.(mp4|mkv|webm|mov)$/i.test(path)))
    readonly property int cell: Math.max(4, config.CellSize)
    readonly property size grid: Qt.size(Math.max(1, Math.round(width / cell)),
                                         Math.max(1, Math.round(height / (cell * 2))))
    readonly property int intervalMs: Math.floor(1000 / Math.max(1, config.FrameRate))
    readonly property bool capped: config.FrameRate > 0
    readonly property int columns: Math.max(5, glyphs.sourceSize.width / 16)

    Item {
        id: sourceFrame
        anchors.fill: parent
        clip: true

        Image {
            anchors.fill: parent
            asynchronous: true
            cache: false
            fillMode: Image.PreserveAspectCrop
            source: view.video ? "" : view.path || "../assets/dusk.png"
        }
        VideoOutput {
            id: output
            anchors.fill: parent
            visible: view.video
            fillMode: VideoOutput.PreserveAspectCrop
        }
    }

    Loader {
        id: sound
        active: view.video && !view.config.Muted
        sourceComponent: AudioOutput {}
    }
    MediaPlayer {
        id: player
        source: view.video ? view.path : ""
        loops: MediaPlayer.Infinite
        videoOutput: output
        audioOutput: sound.item as AudioOutput
        onSourceChanged: Qt.callLater(view.syncPlayer)
        onErrorOccurred: (error, message) => console.warn("ASCII Wallpaper:", message)
    }

    function syncPlayer() {
        if (!video)
            return
        if (paused)
            player.pause()
        else
            player.play()
    }
    onPausedChanged: Qt.callLater(syncPlayer)
    Component.onCompleted: syncPlayer()

    ShaderEffectSource {
        id: frame
        visible: false
        sourceItem: sourceFrame
        hideSource: true
        textureSize: Qt.size(view.grid.width * 2, view.grid.height * 2)
        smooth: true
        live: !view.video || (!view.capped && !view.paused)
        onTextureSizeChanged: scheduleUpdate()
    }
    Timer {
        interval: view.intervalMs
        repeat: true
        running: view.video && view.capped && !view.paused && player.playing
        onTriggered: frame.scheduleUpdate()
    }

    Image {
        id: glyphs
        visible: false
        smooth: true
        source: "../assets/" + ["classic", "dense", "blocks", "directional"][view.config.Ramp] + ".png"
    }

    ShaderEffect {
        id: analysis
        width: view.grid.width
        height: view.grid.height
        blending: false
        property var media: frame
        property size gridSize: view.grid
        property real levels: view.columns - 4
        property real ditherMode: view.config.DitherMode
        property real ditherStrength: view.config.DitherStrength
        property real edgeStrength: view.config.Sobel ? view.config.EdgeStrength : 0
        property real contrast: view.config.Contrast
        property real brightness: view.config.Brightness
        property real gammaValue: view.config.Gamma
        fragmentShader: "shaders/ascii.frag.qsb"
    }
    ShaderEffectSource {
        id: cellData
        visible: false
        sourceItem: analysis
        hideSource: true
        textureSize: view.grid
        smooth: false
    }

    PondWake {
        id: pond
        tracking: !view.paused && view.config.PondWake && view.config.PondStrength > 0
        grid: view.grid
        viewport: Qt.size(view.width, view.height)
        intervalMs: motion.interval
        radius: view.config.PondRadius
        duration: view.config.PondDuration
    }

    // Plasma Folder View handles hover before it reaches the window root.
    // Follow its desktop-sized listener as the containment loads or changes.
    // Smaller listeners belong to widgets. Avoid scanning their subtrees.
    function desktopInput(item: Item): Item {
        if (!item || item === view || !item.visible)
            return null
        if ((item as KQuick.MouseEventListener)?.hoverEnabled
                && item.width >= view.width * 0.75 && item.height >= view.height * 0.75)
            return item
        for (const child of item.children) {
            if ((child.width > 0 && child.width < view.width * 0.75)
                    || (child.height > 0 && child.height < view.height * 0.75))
                continue
            const listener = desktopInput(child)
            if (listener)
                return listener
        }
        return null
    }

    HoverHandler {
        id: hover
        parent: view.desktopInput(view.Window.contentItem) ?? view.Window.contentItem ?? view
        blocking: false
        enabled: !view.paused && (pond.tracking || view.config.Repulsion || view.config.Spotlight)
        onPointChanged: motion.pending = true
        onParentChanged: pond.breakStroke()
        onHoveredChanged: {
            pond.breakStroke()
            motion.pending = true
        }
    }

    // Observe the press before Folder View handles it, then reject it so
    // icons, drag selection and other desktop handlers receive it normally.
    MouseArea {
        parent: view.Window.contentItem ?? view
        anchors.fill: parent
        z: 1000
        visible: view.visible
        enabled: !view.paused && view.config.Ripple
        acceptedButtons: Qt.LeftButton
        onPressed: mouse => {
            mouse.accepted = false
            motion.click = view.mapFromItem(parent, mouse.x, mouse.y)
            motion.started = Date.now()
            motion.phase = 0
        }
    }

    // Coalesce pointer events and stop ticking as soon as the effects settle.
    Timer {
        id: motion
        property bool pending: false
        property point cursor: Qt.point(-5000, -5000)
        property point velocity: Qt.point(0, 0)
        property point click: Qt.point(0, 0)
        property double started: 0
        property real phase: 1
        interval: view.capped ? view.intervalMs : 16
        repeat: true
        running: !view.paused && (pending || pond.active || phase < 1 || velocity.x !== 0 || velocity.y !== 0)
        onTriggered: {
            const v = hover.point.velocity
            if (pending) {
                cursor = hover.hovered ? view.mapFromItem(hover.parent, hover.point.position) : Qt.point(-5000, -5000)
                velocity = hover.hovered ? Qt.point(Math.max(-900, Math.min(900, v.x)),
                                                     Math.max(-900, Math.min(900, v.y))) : Qt.point(0, 0)
                pending = false
            } else {
                const decay = Math.exp(-interval / 85)
                velocity = Math.hypot(velocity.x, velocity.y) < 3 ? Qt.point(0, 0)
                    : Qt.point(velocity.x * decay, velocity.y * decay)
            }
            const now = Date.now()
            if (pond.tracking)
                pond.advance(hover.hovered ? cursor : null, now)
            phase = Math.min(1, (now - started) / 1000)
        }
    }

    ShaderEffect {
        anchors.fill: parent
        property var cells: cellData
        property var atlas: glyphs
        property var offsets: pond.active ? pond.offsets : cellData
        property vector4d pondBounds: pond.bounds
        property real pondStrength: pond.active ? view.config.PondStrength * pond.fade : 0
        property size resolution: Qt.size(width, height)
        property size gridSize: view.grid
        property real columns: view.columns
        property real colorMode: view.config.ColorMode
        property color foreground: view.config.Foreground
        property color background: view.config.Background
        property real scanlines: view.config.Scanlines ? 1 : 0
        property point uMousePos: motion.cursor
        property point uMouseVel: motion.velocity
        property point uClickPos: motion.click
        property real uClickTime: motion.phase
        property real pushRadius: view.config.PushRadius
        property real pushStrength: view.config.Repulsion ? view.config.PushStrength : 0
        property real glowRadius: view.config.GlowRadius
        property real glowStrength: view.config.Spotlight ? view.config.GlowStrength : 0
        property real rippleRadius: view.config.RippleRadius
        property real rippleStrength: view.config.Ripple ? view.config.RippleStrength : 0
        fragmentShader: "shaders/glyphs.frag.qsb"
    }
}
