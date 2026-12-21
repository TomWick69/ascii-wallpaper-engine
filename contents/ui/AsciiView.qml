pragma ComponentBehavior: Bound
import QtQuick
import org.kde.kquickcontrolsaddons as KQuick

Item {
    id: view
    required property var config
    property bool paused: false
    property bool opaque: true

    readonly property string path: config.MediaFile
    readonly property bool video: path !== "" && (config.MediaMode === 2 ||
        (config.MediaMode === 0 && /\.(mp4|mkv|webm|mov)$/i.test(path)))
    readonly property int cell: Math.max(4, config.CellSize)
    readonly property size grid: Qt.size(Math.max(1, Math.round(width / cell)),
                                         Math.max(1, Math.round(height / (cell * 2))))
    readonly property size invGridSize: Qt.size(1 / grid.width, 1 / grid.height)
    readonly property int intervalMs: Math.floor(1000 / Math.max(1, config.FrameRate))
    readonly property bool capped: config.FrameRate > 0
    readonly property int columns: Math.max(5, glyphs.sourceSize.width / 16)
    readonly property bool repulsionActive: config.Repulsion && config.PushStrength > 0
    readonly property bool spotlightActive: config.Spotlight && config.GlowStrength > 0
    readonly property bool pondConfigured: config.PondWake && config.PondStrength > 0
    readonly property bool hoverConfigured: pondConfigured || repulsionActive || spotlightActive
    readonly property int imageSourceCap: Math.max(
        1024,
        Math.ceil(Math.max(width, height) * Screen.devicePixelRatio * 1.25)
    )
    readonly property PondWake pondItem: pondLoader.item as PondWake
    readonly property bool pondActive: !!(pondItem?.active)
    readonly property var videoItem: videoLoader.item

    readonly property bool transitionEnabled: config.Transition !== false
    readonly property real transitionDurationMs: Math.max(300, Math.min(5000, Number(config.TransitionDuration ?? 1.8) * 1000))
    readonly property string transitionNonce: String(config.TransitionNonce ?? "")
    readonly property int transitionModeCfg: Number(config.TransitionMode ?? 0)
    readonly property string transitionFromCfg: String(config.TransitionFrom ?? "")
    readonly property real transitionMaxPower: Math.max(1, Math.min(4, Math.round(Math.log2(Math.max(2, grid.height / 12.5)))))

    property bool captureQueued: false
    property bool analysisQueued: false
    property double lastVideoCaptureMs: 0
    property bool capturedFirstVideoFrame: false

    property bool initialized: false
    property bool hasRenderedMedia: false
    property bool mediaLoaded: false
    property string committedPath: ""
    property string handledNonce: ""

    property bool transitionActive: false
    property bool transitionAnimating: false
    property bool transitionReverse: false
    property bool transitionUseFrozen: false
    property bool transitionUseRaw: false
    property string transitionFromSource: ""
    property bool holdingRaw: false
    property bool waitingForBackdrop: false
    property bool waitingForMedia: false
    property real transitionProgress: 0
    property real transitionElapsed: 0
    property real transitionSeed: 1
    property double transitionStartMs: 0

    function isFreshNonce(nonceStr: string): bool {
        if (!nonceStr || nonceStr === handledNonce)
            return false
        const ts = Number(nonceStr)
        return isFinite(ts) && ts > 0 && Math.abs(Date.now() - ts) < 6000
    }

    function captureNow() {
        if (width <= 0 || height <= 0 || waitingForBackdrop)
            return
        captureQueued = false
        analysisQueued = false
        frame.scheduleUpdate()
        cellData.scheduleUpdate()
        hasRenderedMedia = true
    }

    function requestCapture() {
        if (captureQueued || waitingForBackdrop)
            return
        captureQueued = true
        Qt.callLater(captureNow)
    }

    function requestAnalysis() {
        if (captureQueued || analysisQueued || waitingForBackdrop)
            return
        analysisQueued = true
        Qt.callLater(() => {
            if (!analysisQueued || waitingForBackdrop)
                return
            analysisQueued = false
            if (width > 0 && height > 0)
                cellData.scheduleUpdate()
        })
    }

    function onMediaReady() {
        mediaLoaded = true
        if (waitingForMedia) {
            waitingForMedia = false
            tryBeginTransition()
        } else if (!waitingForBackdrop) {
            requestCapture()
        }
    }

    function onVideoFrame() {
        if (paused)
            return
        if (!capturedFirstVideoFrame) {
            capturedFirstVideoFrame = true
            lastVideoCaptureMs = Date.now()
            onMediaReady()
            return
        }
        if (waitingForBackdrop)
            return
        if (!capped) {
            captureNow()
            return
        }
        // Throttle video frames directly by timestamp instead of running a
        // polling Timer, eliminating 30Hz wakeups and frame-pacing beat jitter.
        const now = Date.now()
        if (now - lastVideoCaptureMs >= intervalMs - 2) {
            lastVideoCaptureMs = now
            captureNow()
        }
    }

    function beginBackdropFreeze() {
        if (width <= 0 || height <= 0) {
            waitingForBackdrop = false
            return
        }
        if (transitionActive && transitionUseFrozen && !transitionReverse
                && transitionProgress < 0.36 && frozenBackdrop.sourceItem !== null) {
            waitingForBackdrop = false
            return
        }
        const activeTransition = transitionLoader.item as Item
        const captureTarget = (transitionActive && !waitingForBackdrop
                && transitionProgress >= 0.36 && activeTransition)
            ? activeTransition : outputEffect
        frozenBackdrop.textureSize = Qt.size(Math.max(1, Math.round(width)),
                                             Math.max(1, Math.round(height)))
        frozenBackdrop.sourceItem = captureTarget
        waitingForBackdrop = true
        frozenBackdrop.scheduleUpdate()
    }

    function tryBeginTransition() {
        if (waitingForBackdrop || waitingForMedia || width <= 0 || height <= 0)
            return
        captureNow()
        transitionSeed = 1.0 + Math.random() * 991.0
        transitionProgress = 0
        transitionElapsed = 0
        transitionStartMs = Date.now()
        transitionActive = true
        transitionAnimating = true
    }

    function finishTransition() {
        transitionAnimating = false
        waitingForBackdrop = false
        waitingForMedia = false
        if (transitionReverse) {
            transitionActive = false
            transitionUseFrozen = false
            transitionUseRaw = false
            transitionFromSource = ""
            holdingRaw = true
            frozenBackdrop.sourceItem = null
            return
        }
        transitionActive = false
        transitionUseFrozen = false
        transitionUseRaw = false
        transitionFromSource = ""
        holdingRaw = false
        frozenBackdrop.sourceItem = null
    }

    function cancelTransition() {
        const keepRaw = transitionReverse
        transitionAnimating = false
        transitionActive = false
        waitingForBackdrop = false
        waitingForMedia = false
        transitionUseFrozen = false
        transitionUseRaw = false
        transitionFromSource = ""
        holdingRaw = keepRaw
        frozenBackdrop.sourceItem = null
        if (!keepRaw)
            requestCapture()
    }

    function checkImageAlreadyReady() {
        if (!waitingForMedia || video)
            return
        const img = imageLoader.item as Image
        if (img && img.status === Image.Ready)
            onMediaReady()
    }

    function startNormalToAscii(fromUri: string) {
        if (pondItem)
            pondItem.reset()
        holdingRaw = false
        transitionReverse = false
        transitionUseFrozen = false
        waitingForBackdrop = false
        frozenBackdrop.sourceItem = null
        if (fromUri && fromUri !== path) {
            transitionFromSource = fromUri
            transitionUseRaw = false
        } else {
            transitionFromSource = ""
            transitionUseRaw = true
        }
        transitionProgress = 0
        transitionElapsed = 0
        transitionActive = true
        transitionAnimating = false
        waitingForMedia = !mediaLoaded
        if (!waitingForMedia)
            tryBeginTransition()
        else
            Qt.callLater(checkImageAlreadyReady)
    }

    function startAsciiToAscii() {
        if (pondItem)
            pondItem.reset()
        holdingRaw = false
        transitionReverse = false
        transitionUseRaw = false
        transitionFromSource = ""
        transitionUseFrozen = true
        waitingForMedia = !mediaLoaded
        beginBackdropFreeze()
        if (!waitingForBackdrop && !waitingForMedia)
            tryBeginTransition()
        else
            Qt.callLater(checkImageAlreadyReady)
    }

    function startAsciiToNormal() {
        if (pondItem)
            pondItem.reset()
        holdingRaw = false
        transitionReverse = true
        transitionUseFrozen = false
        transitionFromSource = ""
        transitionUseRaw = true
        waitingForBackdrop = false
        frozenBackdrop.sourceItem = null
        transitionProgress = 0
        transitionElapsed = 0
        transitionActive = true
        transitionAnimating = false
        waitingForMedia = !(mediaLoaded || hasRenderedMedia)
        if (!waitingForMedia)
            tryBeginTransition()
        else
            Qt.callLater(checkImageAlreadyReady)
    }

    function handleNonceTrigger() {
        if (!initialized || !isFreshNonce(transitionNonce))
            return
        handledNonce = transitionNonce
        if (!transitionEnabled || paused || width <= 0 || height <= 0) {
            if (transitionModeCfg === 3)
                holdingRaw = true
            else
                holdingRaw = false
            return
        }
        if (transitionModeCfg === 1) {
            startNormalToAscii(transitionFromCfg)
        } else if (transitionModeCfg === 3) {
            startAsciiToNormal()
        } else if (transitionModeCfg === 2 && hasRenderedMedia) {
            startAsciiToAscii()
        }
    }

    onWidthChanged: {
        if (transitionActive && !transitionAnimating)
            tryBeginTransition()
        else
            requestCapture()
    }
    onHeightChanged: {
        if (transitionActive && !transitionAnimating)
            tryBeginTransition()
        else
            requestCapture()
    }
    onVideoChanged: {
        lastVideoCaptureMs = 0
        capturedFirstVideoFrame = false
        if (!video && !waitingForBackdrop && !waitingForMedia)
            requestCapture()
    }
    onPathChanged: {
        lastVideoCaptureMs = 0
        capturedFirstVideoFrame = false
        mediaLoaded = false
        if (!initialized || path === committedPath)
            return
        committedPath = path
        if (!transitionEnabled || paused || !hasRenderedMedia || width <= 0 || height <= 0) {
            holdingRaw = false
            return
        }
        if (isFreshNonce(transitionNonce) && (transitionModeCfg === 1 || transitionModeCfg === 3)) {
            handledNonce = transitionNonce
            if (transitionModeCfg === 1)
                startNormalToAscii(transitionFromCfg)
            else
                startAsciiToNormal()
            return
        }
        if (isFreshNonce(transitionNonce) && transitionModeCfg === 2)
            handledNonce = transitionNonce
        startAsciiToAscii()
    }
    onTransitionNonceChanged: {
        if (initialized)
            Qt.callLater(handleNonceTrigger)
    }
    onPausedChanged: {
        if (paused && (transitionActive || waitingForBackdrop || waitingForMedia)) {
            cancelTransition()
        } else if (!paused && video) {
            lastVideoCaptureMs = 0
        }
    }

    Component.onCompleted: {
        initialized = true
        committedPath = path
        if (transitionEnabled && !paused && isFreshNonce(transitionNonce)) {
            handledNonce = transitionNonce
            if (transitionModeCfg === 1)
                startNormalToAscii(transitionFromCfg)
            else if (transitionModeCfg === 3)
                startAsciiToNormal()
        }
    }

    // Keep sourceFrame invisible at rest so high-FPS VideoOutput frame arrivals do not
    // wake the window render loop above the configured FrameRate cap. During Normal<->ASCII
    // transitions, expose sourceFrame directly underneath transitionEffect at full resolution.
    Item {
        id: sourceFrame
        anchors.fill: parent
        z: 0
        visible: view.transitionUseRaw || view.holdingRaw
        clip: true

        Loader {
            id: imageLoader
            anchors.fill: parent
            active: !view.video
            sourceComponent: Image {
                anchors.fill: parent
                asynchronous: true
                cache: false
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: view.imageSourceCap
                sourceSize.height: view.imageSourceCap
                source: view.path || "../assets/dusk.png"
                onStatusChanged: {
                    if (status === Image.Ready)
                        view.onMediaReady()
                }
                onSourceChanged: {
                    if (status === Image.Ready)
                        view.onMediaReady()
                }
                Component.onCompleted: {
                    if (status === Image.Ready)
                        view.onMediaReady()
                }
            }
        }

        Loader {
            id: videoLoader
            anchors.fill: parent
            active: view.video
            source: "VideoSource.qml"
        }
    }

    // Optional full-resolution backdrop when transitioning directly from a different
    // normal wallpaper into an ASCII wallpaper.
    Loader {
        id: fromBackdrop
        anchors.fill: parent
        z: 0
        active: view.transitionFromSource !== ""
        sourceComponent: Image {
            anchors.fill: parent
            asynchronous: false
            cache: false
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: view.imageSourceCap
            sourceSize.height: view.imageSourceCap
            source: view.transitionFromSource
        }
    }

    Binding {
        target: videoLoader.item
        property: "mediaSource"
        value: view.path
        when: videoLoader.status === Loader.Ready
    }
    Binding {
        target: videoLoader.item
        property: "paused"
        value: view.paused
        when: videoLoader.status === Loader.Ready
    }
    Binding {
        target: videoLoader.item
        property: "muted"
        value: view.config.Muted
        when: videoLoader.status === Loader.Ready
    }
    Connections {
        target: videoLoader.item
        ignoreUnknownSignals: true
        function onFrameArrived() {
            view.onVideoFrame()
        }
    }

    ShaderEffectSource {
        id: frame
        visible: false
        sourceItem: sourceFrame
        hideSource: false
        textureSize: Qt.size(view.grid.width * 2, view.grid.height * 2)
        smooth: true
        live: false
        onTextureSizeChanged: view.requestCapture()
    }

    Image {
        id: glyphs
        visible: false
        smooth: true
        source: "../assets/" + ["classic", "dense", "blocks", "directional"][view.config.Ramp] + ".png"
    }

    ShaderEffect {
        id: analysis
        visible: false
        width: view.grid.width
        height: view.grid.height
        blending: false
        property var media: frame
        property size gridSize: view.grid
        property size invGridSize: view.invGridSize
        property real levels: view.columns - 4
        property real ditherMode: view.config.DitherMode
        property real ditherStrength: view.config.DitherStrength
        property real edgeStrength: view.config.Sobel ? view.config.EdgeStrength : 0
        property real contrast: view.config.Contrast
        property real brightness: view.config.Brightness
        property real invGamma: 1 / Math.max(view.config.Gamma, 0.1)
        fragmentShader: "shaders/ascii.frag.qsb"

        onGridSizeChanged: view.requestAnalysis()
        onLevelsChanged: view.requestAnalysis()
        onDitherModeChanged: view.requestAnalysis()
        onDitherStrengthChanged: view.requestAnalysis()
        onEdgeStrengthChanged: view.requestAnalysis()
        onContrastChanged: view.requestAnalysis()
        onBrightnessChanged: view.requestAnalysis()
        onInvGammaChanged: view.requestAnalysis()
    }
    ShaderEffectSource {
        id: cellData
        visible: false
        sourceItem: analysis
        hideSource: false
        textureSize: view.grid
        smooth: false
        live: false
    }

    // Load the 3-buffer PondWake solver only when PondWake is enabled in config.
    Loader {
        id: pondLoader
        active: view.pondConfigured
        sourceComponent: PondWake {
            tracking: !view.paused && !view.transitionActive && !view.holdingRaw && view.pondConfigured
            grid: view.grid
            viewport: Qt.size(view.width, view.height)
            intervalMs: motion.interval
            radius: view.config.PondRadius
            duration: view.config.PondDuration
        }
    }

    // Plasma Folder View handles hover before it reaches the window root.
    // Follow its desktop-sized listener as the containment loads or changes.
    // Smaller listeners belong to widgets. Avoid scanning their subtrees.
    function desktopInput(item: Item, minW: real, minH: real): Item {
        if (!item || item === view || !item.visible)
            return null
        if ((item as KQuick.MouseEventListener)?.hoverEnabled
                && item.width >= minW && item.height >= minH)
            return item
        for (const child of item.children) {
            if ((child.width > 0 && child.width < minW)
                    || (child.height > 0 && child.height < minH))
                continue
            const listener = desktopInput(child, minW, minH)
            if (listener)
                return listener
        }
        return null
    }

    HoverHandler {
        id: hover
        property real lastRawX: -1e9
        property real lastRawY: -1e9
        property bool lastHovered: false
        parent: view.hoverConfigured
            ? (view.desktopInput(view.Window.contentItem, view.width * 0.75, view.height * 0.75)
               ?? view.Window.contentItem ?? view)
            : view
        blocking: false
        enabled: !view.paused && view.hoverConfigured
        onPointChanged: {
            // Qt 6's QQuickDeliveryAgent re-delivers frame-sync hover events every
            // 100ms even for a stationary pointer; ignore unchanged coordinates so
            // static wallpapers stay at 0% idle CPU/GPU instead of looping at 10Hz.
            const pos = hover.point.position
            if (hover.hovered === lastHovered
                    && Math.abs(pos.x - lastRawX) < 0.25
                    && Math.abs(pos.y - lastRawY) < 0.25)
                return
            lastHovered = hover.hovered
            lastRawX = pos.x
            lastRawY = pos.y
            motion.pending = true
        }
        onParentChanged: {
            lastRawX = -1e9
            lastRawY = -1e9
            if (view.pondItem)
                view.pondItem.breakStroke()
        }
        onHoveredChanged: {
            lastHovered = hover.hovered
            if (!hover.hovered) {
                lastRawX = -1e9
                lastRawY = -1e9
            }
            if (view.pondItem)
                view.pondItem.breakStroke()
            motion.pending = true
        }
    }

    // Observe the press before Folder View handles it, then reject it so
    // icons, drag selection and other desktop handlers receive it normally.
    MouseArea {
        parent: view.Window.contentItem ?? view
        anchors.fill: parent
        z: 1000
        visible: view.visible && !view.paused && view.config.Ripple && view.config.RippleStrength > 0
        enabled: visible
        acceptedButtons: Qt.LeftButton
        onPressed: mouse => {
            mouse.accepted = false
            motion.click = view.mapFromItem(parent, mouse.x, mouse.y)
            motion.started = Date.now()
            motion.phase = 0
        }
    }

    // Vsync-locked transition animation clock, detached whenever idle.
    FrameAnimation {
        id: transitionClock
        running: !view.paused && view.transitionAnimating
        onTriggered: {
            const elapsedMs = Math.max(0, Date.now() - view.transitionStartMs)
            const dur = view.transitionReverse
                ? Math.max(300, view.transitionDurationMs * 0.85)
                : view.transitionDurationMs
            view.transitionElapsed = elapsedMs / 1000.0
            view.transitionProgress = Math.min(1.0, elapsedMs / dur)
            if (view.transitionProgress >= 1.0)
                view.finishTransition()
        }
    }

    // Failsafe so an unreadable file or stalled loader can never freeze the backdrop.
    Timer {
        id: transitionWaitFailsafe
        interval: 2500
        repeat: false
        running: view.waitingForBackdrop || view.waitingForMedia
        onTriggered: view.cancelTransition()
    }

    // Pointer-effects timer only — stops completely during idle playback so
    // video wallpapers wake zero JS timers when the pointer is at rest.
    Timer {
        id: motion
        property bool pending: false
        property bool cursorHovered: false
        property point cursor: Qt.point(-5000, -5000)
        property point velocity: Qt.point(0, 0)
        property point click: Qt.point(0, 0)
        property double started: 0
        property real phase: 1
        readonly property real velocityDecay: Math.exp(-interval / 85)
        readonly property bool motionActive: pending || view.pondActive || phase < 1
                                             || velocity.x !== 0 || velocity.y !== 0
        interval: view.capped ? view.intervalMs : 16
        repeat: true
        running: !view.paused && motionActive
        onTriggered: {
            if (!motionActive)
                return
            if (pending) {
                cursorHovered = hover.hovered
                const nextCursor = hover.hovered
                    ? view.mapFromItem(hover.parent, hover.point.position)
                    : Qt.point(-5000, -5000)
                if (Math.abs(nextCursor.x - cursor.x) >= 0.25
                        || Math.abs(nextCursor.y - cursor.y) >= 0.25) {
                    cursor = nextCursor
                }
                if (hover.hovered && view.repulsionActive) {
                    const v = hover.point.velocity
                    const vx = Math.max(-900, Math.min(900, v.x))
                    const vy = Math.max(-900, Math.min(900, v.y))
                    if (vx !== velocity.x || vy !== velocity.y)
                        velocity = Qt.point(vx, vy)
                } else if (velocity.x !== 0 || velocity.y !== 0) {
                    velocity = Qt.point(0, 0)
                }
                pending = false
            } else if (velocity.x !== 0 || velocity.y !== 0) {
                if (!view.repulsionActive) {
                    velocity = Qt.point(0, 0)
                } else {
                    const vx = velocity.x
                    const vy = velocity.y
                    velocity = (vx * vx + vy * vy < 9) ? Qt.point(0, 0)
                        : Qt.point(vx * velocityDecay, vy * velocityDecay)
                }
            }
            const pond = view.pondItem
            const needClock = !!(pond?.tracking) || phase < 1
            const now = needClock ? Date.now() : 0
            if (pond && pond.tracking)
                pond.advance(hover.hovered ? cursor : null, now)
            if (phase < 1)
                phase = Math.min(1, (now - started) / 1000)
        }
    }

    ShaderEffect {
        id: outputEffect
        anchors.fill: parent
        z: view.waitingForBackdrop ? 1 : 0
        visible: (!view.transitionActive && !view.holdingRaw) || view.waitingForBackdrop
        blending: !view.opaque || view.opacity < 1

        readonly property real activePush: (motion.cursorHovered && view.repulsionActive)
                                           ? view.config.PushStrength : 0
        readonly property real activeGlow: (motion.cursorHovered && view.spotlightActive)
                                           ? view.config.GlowStrength : 0
        readonly property real activeMouseR: Math.max(activePush > 0 ? view.config.PushRadius : 0,
                                                      activeGlow > 0 ? view.config.GlowRadius : 0)
        readonly property bool rippleActive: view.config.Ripple && view.config.RippleStrength > 0
                                             && motion.phase < 1
        readonly property real rippleMinR: Math.max(0, rippleCenter - 72)
        readonly property real rippleMaxR: rippleCenter + 72

        property var cells: cellData
        property var atlas: glyphs
        property var offsets: view.pondActive && view.pondItem ? view.pondItem.offsets : cellData
        property vector4d pondBounds: view.pondItem ? view.pondItem.bounds : Qt.vector4d(0, 0, 0, 0)
        property real pondAmount: view.pondActive && view.pondItem
                                  ? Math.sqrt(Math.max(0, view.config.PondStrength * view.pondItem.fade)) : 0
        property size resolution: Qt.size(width, height)
        property size gridScale: Qt.size(view.grid.width / Math.max(1, width),
                                         view.grid.height / Math.max(1, height))
        property size gridSize: view.grid
        property size invGridSize: view.invGridSize
        property real invColumns: 1 / view.columns
        property real colorMode: view.config.ColorMode
        property color foreground: view.config.Foreground
        property color background: view.config.Background
        property real scanlines: view.config.Scanlines ? 1 : 0
        property point uMousePos: motion.cursor
        property point uMouseVel: motion.velocity
        property point uClickPos: motion.click
        property real mouseMaxR2: activeMouseR * activeMouseR
        property real pushRadius: view.config.PushRadius
        property real pushStrength: activePush
        property real glowRadius: view.config.GlowRadius
        property real glowStrength: activeGlow
        property real rippleCenter: motion.phase * view.config.RippleRadius
        property real rippleScale: rippleActive ? 16 * view.config.RippleStrength * (1 - motion.phase) : 0
        property size rippleBounds2: rippleActive ? Qt.size(rippleMinR * rippleMinR, rippleMaxR * rippleMaxR)
                                                  : Qt.size(0, 0)
        fragmentShader: view.pondActive ? "shaders/glyphs_pond.frag.qsb" : "shaders/glyphs.frag.qsb"
    }

    // Frozen snapshot of the previous rendered ASCII wallpaper during ASCII->ASCII switches.
    // Must stay visible (behind outputEffect) during the 1-frame capture so Qt Quick runs scheduleUpdate().
    ShaderEffectSource {
        id: frozenBackdrop
        anchors.fill: parent
        z: view.waitingForBackdrop ? 0 : 1
        visible: view.waitingForBackdrop || (view.transitionActive && view.transitionUseFrozen)
        live: false
        hideSource: false
        smooth: false
        sourceItem: null
        onScheduledUpdateCompleted: {
            if (view.waitingForBackdrop) {
                view.waitingForBackdrop = false
                view.tryBeginTransition()
            }
        }
    }

    // Load the coarse-to-fine transition shader only while a transition is running.
    Loader {
        id: transitionLoader
        anchors.fill: parent
        z: 2
        active: view.transitionActive && !view.waitingForBackdrop
        sourceComponent: ShaderEffect {
            anchors.fill: parent
            blending: true

            property var media: frame
            property var cells: cellData
            property var atlas: glyphs
            property color foreground: view.config.Foreground
            property color background: view.config.Background
            property size resolution: Qt.size(width, height)
            property size gridSize: view.grid
            property size invGridSize: view.invGridSize
            property size gridScale: Qt.size(view.grid.width / Math.max(1, width),
                                             view.grid.height / Math.max(1, height))
            property real invColumns: 1 / view.columns
            property real levels: view.columns - 4
            property real colorMode: view.config.ColorMode
            property real scanlines: view.config.Scanlines ? 1 : 0
            property real contrast: view.config.Contrast
            property real brightness: view.config.Brightness
            property real invGamma: 1 / Math.max(view.config.Gamma, 0.1)
            property real ditherMode: view.config.DitherMode
            property real ditherStrength: view.config.DitherStrength
            property real progress: view.transitionReverse ? (1.0 - view.transitionProgress) : view.transitionProgress
            property real elapsed: view.transitionElapsed
            property real maxPower: view.transitionMaxPower
            property real seed: view.transitionSeed
            property real transitionStyle: Number(view.config.TransitionStyle ?? 0)
            fragmentShader: "shaders/transition.frag.qsb"
        }
    }
}
