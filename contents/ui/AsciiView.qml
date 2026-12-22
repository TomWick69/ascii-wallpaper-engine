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
    // Cells cover whole device pixels so every glyph is drawn identically. The
    // grid may hang over the screen by a fraction of a cell; "stage" centers it.
    readonly property real dpr: Math.max(1, Screen.devicePixelRatio)
    readonly property real cell: Math.max(4, Math.round(config.CellSize * dpr)) / dpr
    readonly property size grid: Qt.size(Math.max(1, Math.ceil(width / cell - 0.01)),
                                         Math.max(1, Math.ceil(height / (cell * 2) - 0.01)))
    readonly property size invGridSize: Qt.size(1 / grid.width, 1 / grid.height)
    readonly property int intervalMs: Math.floor(1000 / Math.max(1, config.FrameRate))
    readonly property bool capped: config.FrameRate > 0
    readonly property int ramp: Math.max(0, Math.min(3, config.Ramp))
    readonly property string rampName: ["classic", "dense", "blocks", "directional"][ramp]
    // Brightness levels per strip, followed by four edge strokes.
    readonly property int levels: [10, 95, 5, 6][ramp]
    readonly property int columns: levels + 4
    // How strongly the picture tints the background behind the characters.
    readonly property real tileFill: Math.max(0, Math.min(1, Number(config.TileFill ?? 0.7)))
    // Dark ink on light paper: characters get denser where the picture is dark.
    readonly property bool inverted: lightness(config.Background)
        > (config.ColorMode > 0 ? lightness(config.Foreground) : 0.4)
    function lightness(c: color): real {
        return 0.2126 * c.r * c.r + 0.7152 * c.g * c.g + 0.0722 * c.b * c.b
    }
    // The same hue at full brightness, so that light effects glow with dark ink.
    function vivid(c: color): color {
        const peak = Math.max(c.r, c.g, c.b)
        return peak > 0.01 ? Qt.rgba(c.r / peak, c.g / peak, c.b / peak, 1) : Qt.rgba(1, 1, 1, 1)
    }
    // Half an atlas texel: keeps displaced glyphs from sampling their neighbors.
    readonly property real tileInset: 0.5 / Math.min(32, cell * dpr)
    readonly property bool repulsionActive: config.Repulsion && config.PushStrength > 0
    readonly property bool spotlightActive: config.Spotlight && config.GlowStrength > 0
    readonly property bool pondConfigured: config.PondWake && config.PondStrength > 0
    readonly property bool hoverConfigured: pondConfigured || repulsionActive || spotlightActive
    readonly property string imageSource: path || "../assets/dusk.png"
    readonly property PondWake pondItem: pondLoader.item as PondWake
    readonly property bool pondActive: !!(pondItem?.active)
    readonly property var videoItem: videoLoader.item

    readonly property bool transitionEnabled: config.Transition !== false
    readonly property real transitionDurationMs: Math.max(300, Math.min(5000, Number(config.TransitionDuration ?? 2.4) * 1000))
    readonly property string transitionNonce: String(config.TransitionNonce ?? "")
    readonly property int transitionModeCfg: Number(config.TransitionMode ?? 0)
    readonly property string transitionFromCfg: String(config.TransitionFrom ?? "")
    readonly property int transitionSteps: Math.max(1, Math.min(4, Math.round(Math.log2(Math.max(2, grid.height / 16)))))

    // In the order of the TransitionStyle setting. Every style has its own
    // shader and only pays for what it draws: "coarse" analyzes the picture
    // with larger characters too (2: every size, 1: just the largest), "large"
    // loads the glyphs at full size.
    readonly property var transitionStyles: [
        { shader: "resolution", coarse: 2, large: true },
        { shader: "quadtree", coarse: 2, large: true },
        { shader: "rain", coarse: 0, large: true },
        { shader: "burn", coarse: 0, large: false },
        { shader: "blackhole", coarse: 0, large: true },
        { shader: "shockwave", coarse: 0, large: false },
        { shader: "flap", coarse: 1, large: true },
        { shader: "glitch", coarse: 0, large: false },
        { shader: "hex", coarse: 0, large: false },
        { shader: "crt", coarse: 0, large: false }
    ]
    readonly property var transitionStyle: transitionStyles[Number(config.TransitionStyle ?? 0)] ?? transitionStyles[0]

    property bool captureQueued: false
    property bool analysisQueued: false
    property double nextVideoCaptureMs: 0
    property bool capturedFirstVideoFrame: false

    property bool initialized: false
    property bool hasRenderedMedia: false
    readonly property int imageStatus: (imageLoader.item as Image)?.status ?? Image.Null
    readonly property bool mediaLoaded: video ? capturedFirstVideoFrame : imageStatus === Image.Ready
    // Set from the moment the path changes until every dependent binding settled.
    property bool switchPending: false
    property string committedPath: ""
    property string handledNonce: ""

    property bool transitionActive: false
    property bool transitionAnimating: false
    property bool transitionReverse: false
    property bool transitionUseFrozen: false
    property ShaderEffectSource snapshot: null
    property ShaderEffectSource nextSnapshot: null
    property bool transitionUseRaw: false
    property string transitionFromSource: ""
    property bool holdingRaw: false
    property bool waitingForBackdrop: false
    property bool waitingForMedia: false
    // The full-resolution picture is only needed while it is on screen.
    readonly property string rawSource: transitionFromSource !== "" ? transitionFromSource
        : (!video && (transitionUseRaw || holdingRaw)) ? imageSource : ""
    readonly property bool waitingForRaw: rawLoader.active
        && (rawLoader.item as Image)?.status === Image.Loading
    property real transitionProgress: 0
    property real transitionElapsed: 0
    property double transitionTriggerMs: 0
    property real transitionSeed: 1

    function isFreshNonce(nonceStr: string): bool {
        if (!nonceStr || nonceStr === handledNonce)
            return false
        const ts = Number(nonceStr)
        return isFinite(ts) && ts > 0 && Math.abs(Date.now() - ts) < 6000
    }

    function captureNow() {
        // Clear the flags first: returning early with one still set would
        // silently drop every later request.
        captureQueued = false
        if (width <= 0 || height <= 0 || waitingForBackdrop || switchPending || !mediaLoaded)
            return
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

    onMediaLoadedChanged: {
        if (!mediaLoaded || switchPending)
            return
        if (waitingForMedia) {
            waitingForMedia = false
            tryBeginTransition()
        } else if (!waitingForBackdrop) {
            requestCapture()
        }
    }
    onImageStatusChanged: {
        // Keep the last good picture instead of waiting for an unreadable file.
        if (imageStatus === Image.Error && waitingForMedia)
            Qt.callLater(cancelTransition)
    }
    onWaitingForRawChanged: {
        if (!waitingForRaw && !transitionAnimating)
            Qt.callLater(tryBeginTransition)
    }

    // Follow a fixed schedule instead of measuring from the last capture, which
    // rounds 25 fps down to 15 on a 30 fps clip. The tolerance absorbs decoder
    // jitter and cannot raise the average above the limit.
    function captureDue(now: double): bool {
        if (!capped)
            return true
        const step = 1000 / config.FrameRate
        if (now < nextVideoCaptureMs - step * 0.2)
            return false
        nextVideoCaptureMs = now > nextVideoCaptureMs + step ? now + step : nextVideoCaptureMs + step
        return true
    }

    function onVideoFrame() {
        if (paused || (capturedFirstVideoFrame && waitingForBackdrop) || !captureDue(Date.now()))
            return
        if (capturedFirstVideoFrame)
            captureNow()
        else
            capturedFirstVideoFrame = true
    }

    // Capture what is on screen, also half way through another transition. The
    // new snapshot is a separate item because that transition may still be
    // drawing from the previous one.
    function takeSnapshot() {
        nextSnapshot?.destroy()
        nextSnapshot = null
        if (width <= 0 || height <= 0) {
            waitingForBackdrop = false
            return
        }
        const running = transitionLoader.item as Item
        nextSnapshot = snapshotComponent.createObject(stage, {
            sourceItem: running && transitionProgress > 0 ? running : outputEffect,
            textureSize: Qt.size(Math.max(1, Math.round(stage.width * dpr)),
                                 Math.max(1, Math.round(stage.height * dpr)))
        })
        waitingForBackdrop = true
    }

    function useSnapshot() {
        const previous = snapshot
        snapshot = nextSnapshot
        nextSnapshot = null
        previous?.destroy()
        transitionProgress = 0
        waitingForBackdrop = false
        tryBeginTransition()
    }

    function dropSnapshots() {
        const old = [snapshot, nextSnapshot]
        waitingForBackdrop = false
        snapshot = null
        nextSnapshot = null
        old.forEach(item => item?.destroy())
    }

    function tryBeginTransition() {
        if (waitingForBackdrop || waitingForMedia || waitingForRaw || transitionAnimating
                || !(transitionUseRaw || transitionUseFrozen || transitionFromSource)
                || width <= 0 || height <= 0)
            return
        captureNow()
        transitionSeed = 1.0 + Math.random() * 991.0
        transitionProgress = 0
        transitionElapsed = 0
        transitionActive = true
        transitionClock.reset()
        transitionAnimating = true
    }

    function finishTransition() {
        transitionAnimating = false
        waitingForMedia = false
        if (transitionReverse) {
            transitionActive = false
            transitionUseFrozen = false
            transitionUseRaw = false
            transitionFromSource = ""
            holdingRaw = true
            dropSnapshots()
            return
        }
        transitionActive = false
        transitionUseFrozen = false
        transitionUseRaw = false
        transitionFromSource = ""
        holdingRaw = false
        dropSnapshots()
    }

    function cancelTransition() {
        const keepRaw = transitionReverse
        transitionAnimating = false
        transitionActive = false
        waitingForMedia = false
        transitionUseFrozen = false
        transitionUseRaw = false
        transitionFromSource = ""
        holdingRaw = keepRaw
        dropSnapshots()
        if (!keepRaw)
            requestCapture()
    }

    function startNormalToAscii(fromUri: string) {
        if (transitionActive && transitionProgress > 0) {
            // Neither picture is fully there. Continue from what is on screen.
            startFromSnapshot()
            return
        }
        if (pondItem)
            pondItem.reset()
        transitionReverse = false
        transitionUseFrozen = false
        dropSnapshots()
        if (fromUri && fromUri !== path) {
            transitionFromSource = fromUri
            transitionUseRaw = false
        } else {
            transitionFromSource = ""
            transitionUseRaw = true
        }
        // Released last so an already visible picture is never unloaded.
        holdingRaw = false
        transitionProgress = 0
        transitionElapsed = 0
        transitionActive = true
        transitionAnimating = false
        waitingForMedia = !mediaLoaded
        tryBeginTransition()
    }

    function startFromSnapshot() {
        if (pondItem)
            pondItem.reset()
        transitionAnimating = false
        waitingForMedia = !mediaLoaded
        // First: a running transition stops following the settings below.
        takeSnapshot()
        holdingRaw = false
        transitionReverse = false
        transitionUseRaw = false
        transitionFromSource = ""
        transitionUseFrozen = true
        tryBeginTransition()
    }

    function startAsciiToNormal() {
        if (pondItem)
            pondItem.reset()
        transitionTriggerMs = Date.now()
        holdingRaw = false
        transitionReverse = true
        transitionUseFrozen = false
        transitionFromSource = ""
        transitionUseRaw = true
        dropSnapshots()
        transitionProgress = 0
        transitionElapsed = 0
        transitionAnimating = false
        // The ASCII picture stays up until the full-resolution one is decoded.
        waitingForMedia = !(mediaLoaded || hasRenderedMedia)
        tryBeginTransition()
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
            startFromSnapshot()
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
        nextVideoCaptureMs = 0
        capturedFirstVideoFrame = false
        if (!video && !waitingForBackdrop && !waitingForMedia)
            requestCapture()
    }
    onPathChanged: {
        nextVideoCaptureMs = 0
        capturedFirstVideoFrame = false
        if (!initialized || path === committedPath)
            return
        committedPath = path
        // The Image still reports the previous file as ready at this point.
        // Decide once its source binding and the other settings have followed.
        switchPending = true
        Qt.callLater(commitPath)
    }
    function commitPath() {
        if (!switchPending)
            return
        switchPending = false
        if (!transitionEnabled || paused || !hasRenderedMedia || width <= 0 || height <= 0) {
            holdingRaw = false
            if (mediaLoaded)
                requestCapture()
            return
        }
        const fresh = isFreshNonce(transitionNonce)
        if (fresh)
            handledNonce = transitionNonce
        if (fresh && transitionModeCfg === 1)
            startNormalToAscii(transitionFromCfg)
        else if (fresh && transitionModeCfg === 3)
            startAsciiToNormal()
        else
            startFromSnapshot()
    }
    onTransitionNonceChanged: {
        if (initialized)
            Qt.callLater(handleNonceTrigger)
    }
    onPausedChanged: {
        if (paused && (transitionActive || transitionReverse && transitionUseRaw
                       || waitingForBackdrop || waitingForMedia)) {
            cancelTransition()
        } else if (!paused && video) {
            nextVideoCaptureMs = 0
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

    // Screen-resolution picture, decoded only for fades to or from a normal
    // wallpaper. The first load blocks so Plasma never shows an empty desktop.
    Loader {
        id: rawLoader
        anchors.fill: parent
        active: view.rawSource !== ""
        sourceComponent: Image {
            asynchronous: view.hasRenderedMedia
            cache: false
            autoTransform: true
            fillMode: Image.PreserveAspectCrop
            // In device pixels: Qt only adapts sourceSize to the screen's
            // scaling for vector graphics.
            sourceSize: Qt.size(Math.ceil(view.width * view.dpr), Math.ceil(view.height * view.dpr))
            source: view.rawSource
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
        // Square 2x4 texels per cell. Video arrives at its own resolution, so
        // capture it a bit finer to keep the box filter from skipping pixels.
        textureSize: Qt.size(view.grid.width * (view.video ? 3 : 2),
                             view.grid.height * (view.video ? 6 : 4))
        mipmap: view.transitionActive && view.transitionStyle.coarse > 0
        smooth: true
        live: false
        onTextureSizeChanged: view.requestCapture()
    }

    Image {
        id: glyphs
        visible: false
        smooth: true
        // Scaled while loading so glyphs map 1:1 onto device pixels.
        sourceSize: Qt.size(Math.round(view.columns * view.cell * view.dpr), Math.round(view.cell * 2 * view.dpr))
        source: "../assets/" + view.rampName + ".png"
    }

    // Measured ink per glyph, see tools/generate_atlas.py.
    Image {
        id: inkTable
        visible: false
        smooth: false
        source: "../assets/" + view.rampName + "_ink.png"
    }

    // Picks a character and its colors for every cell. Two rows of output per
    // cell: glyph color and index, then tile color. With "power" the cells are
    // 2, 4, 8 or 16 times as large.
    component CellAnalysis: ShaderEffect {
        property int power: 0
        readonly property real cellScale: Math.pow(2, power)
        width: gridSize.width
        height: 2 * gridSize.height
        blending: false
        property var media: frame
        property var ink: inkTable
        property size gridSize: Qt.size(Math.ceil(view.grid.width / cellScale),
                                        Math.ceil(view.grid.height / cellScale))
        property size cellUv: Qt.size(cellScale / view.grid.width, cellScale / view.grid.height)
        // Corrects the mip level: "frame" has 2 texels per cell across, 3 for video.
        property real lodBias: power ? (view.video ? -1.585 : -1) : -8
        property real inverted: view.inverted ? 1 : 0
        property real levels: view.levels
        property real ditherMode: power ? 0 : view.config.DitherMode
        property real ditherStrength: view.config.DitherStrength
        property real edgeStrength: view.config.Sobel ? view.config.EdgeStrength : 0
        property real contrast: view.config.Contrast
        property real brightness: view.config.Brightness
        property real invGamma: 1 / Math.max(view.config.Gamma, 0.1)
        property real colorMode: view.config.ColorMode
        property real tileFill: view.tileFill
        property color foreground: view.config.Foreground
        property color background: view.config.Background
        fragmentShader: "shaders/ascii.frag.qsb"
    }
    component CoarseCells: ShaderEffectSource {
        id: coarse
        required property int power
        required property bool wanted
        visible: false
        sourceItem: wanted ? reducer : null
        hideSource: true
        smooth: false
        textureSize: Qt.size(reducer.width, reducer.height)
        CellAnalysis {
            id: reducer
            power: coarse.power
        }
    }

    CellAnalysis {
        id: analysis
        visible: false
        onGridSizeChanged: view.requestAnalysis()
        onLevelsChanged: view.requestAnalysis()
        onInvertedChanged: view.requestAnalysis()
        onDitherModeChanged: view.requestAnalysis()
        onDitherStrengthChanged: view.requestAnalysis()
        onEdgeStrengthChanged: view.requestAnalysis()
        onContrastChanged: view.requestAnalysis()
        onBrightnessChanged: view.requestAnalysis()
        onInvGammaChanged: view.requestAnalysis()
        onColorModeChanged: view.requestAnalysis()
        onTileFillChanged: view.requestAnalysis()
        onForegroundChanged: view.requestAnalysis()
        onBackgroundChanged: view.requestAnalysis()
    }

    ShaderEffectSource {
        id: cellData
        visible: false
        sourceItem: analysis
        hideSource: false
        textureSize: Qt.size(analysis.width, analysis.height)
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
            viewport: Qt.size(stage.width, stage.height)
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
        readonly property bool ripples: view.config.Ripple && view.config.RippleStrength > 0
        visible: view.visible && !view.paused && (ripples || view.pondConfigured)
        enabled: visible
        acceptedButtons: Qt.LeftButton
        onPressed: mouse => {
            mouse.accepted = false
            const point = stage.mapFromItem(parent, mouse.x, mouse.y)
            if (view.pondItem) {
                view.pondItem.drop(point)
                motion.pending = true
            }
            if (ripples) {
                motion.click = point
                motion.started = Date.now()
                motion.phase = 0
            }
        }
    }

    // Vsync-locked transition animation clock, detached whenever idle.
    FrameAnimation {
        id: transitionClock
        property double startMs: 0
        property real durationMs: 1
        running: !view.paused && view.transitionAnimating
        onTriggered: {
            // Start on the first drawn frame, so compiling the shader does not
            // skip the opening. From then on follow the wall clock.
            if (currentFrame < 2)
                return
            const now = Date.now()
            if (currentFrame === 2) {
                startMs = now
                durationMs = view.transitionDurationMs
                if (view.transitionReverse) {
                    // Wallpaper switchers swap plugins 0.85 durations after the
                    // trigger. Make up for the time spent loading the picture.
                    const full = Math.max(300, durationMs * 0.85)
                    durationMs = Math.max(full * 0.6, full - (now - view.transitionTriggerMs))
                }
            }
            view.transitionElapsed = Math.max(0, now - startMs) / 1000
            view.transitionProgress = Math.min(1.0, (now - startMs) / durationMs)
            if (view.transitionProgress >= 1.0)
                view.finishTransition()
        }
    }

    // Qt returns the memory of a finished transition while drawing the next
    // frame, which a still picture may never need. Ask for one.
    onTransitionActiveChanged: {
        if (!transitionActive)
            transitionCleanup.restart()
    }
    Timer {
        id: transitionCleanup
        interval: 200
        onTriggered: outputEffect.update()
    }

    // Failsafe so an unreadable file or stalled loader can never freeze the backdrop.
    Timer {
        id: transitionWaitFailsafe
        interval: 2500
        repeat: false
        running: view.waitingForBackdrop || view.waitingForMedia || view.waitingForRaw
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
                    ? stage.mapFromItem(hover.parent, hover.point.position)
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

    Item {
        id: stage
        width: view.grid.width * view.cell
        height: view.grid.height * view.cell * 2
        x: Math.floor((view.width - width) * 0.5 * view.dpr) / view.dpr
        y: Math.floor((view.height - height) * 0.5 * view.dpr) / view.dpr

        // Input of the ASCII pass. Hidden at rest: it is only sampled off screen.
        Item {
            id: sourceFrame
            anchors.fill: parent
            z: 0
            visible: view.video && (view.transitionUseRaw || view.holdingRaw)
            clip: true

            Loader {
                id: imageLoader
                anchors.fill: parent
                active: !view.video
                sourceComponent: Image {
                    asynchronous: true
                    cache: false
                    autoTransform: true
                    fillMode: Image.PreserveAspectCrop
                    // Decode straight to the texels the grid needs. Qt box-filters
                    // while decoding, which is both smaller and more accurate than
                    // minifying a large texture.
                    sourceSize: Qt.size(view.grid.width * 2, view.grid.height * 4)
                    source: view.imageSource
                }
            }

            Loader {
                id: videoLoader
                anchors.fill: parent
                active: view.video
                source: "VideoSource.qml"
            }
        }

        ShaderEffect {
            id: outputEffect
            anchors.fill: parent
            visible: !view.transitionActive && !view.holdingRaw
                     || view.nextSnapshot !== null && view.nextSnapshot.sourceItem === outputEffect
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
            property var water: view.pondActive && view.pondItem ? view.pondItem : cellData
            property real pondAmount: view.pondActive && view.pondItem
                                      ? Math.sqrt(view.config.PondStrength) * view.pondItem.fade : 0
            property real pondLight: pondAmount * 2.6
            property size resolution: Qt.size(width, height)
            property size gridScale: Qt.size(view.grid.width / Math.max(1, width),
                                             view.grid.height / Math.max(1, height))
            property size gridSize: view.grid
            property size invGridSize: view.invGridSize
            property real invColumns: 1 / view.columns
            property real tileInset: view.tileInset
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

        // What was on screen before a switch. Created for the transition and
        // destroyed after it, which also frees its texture. It has to be visible
        // to get captured, so it hides behind everything else.
        Component {
            id: snapshotComponent
            ShaderEffectSource {
                id: capture
                anchors.fill: parent
                z: -1
                visible: view.nextSnapshot === capture
                live: false
                smooth: true
                onScheduledUpdateCompleted: {
                    if (view.nextSnapshot === capture)
                        view.useSnapshot()
                }
            }
        }

        // Load the transition shader only while a transition is running.
        Loader {
            id: transitionLoader
            anchors.fill: parent
            z: 2
            active: view.transitionActive
            sourceComponent: ShaderEffect {
                id: transitionEffect
                anchors.fill: parent
                blending: !view.opaque || view.opacity < 1
                // Shown before the clock starts, so the shader is compiled by then.
                visible: view.transitionReverse || view.snapshot !== null || view.transitionAnimating
                         || view.transitionProgress > 0

                readonly property var style: view.transitionStyle
                readonly property bool usesRaw: view.snapshot === null
                property real steps: view.transitionSteps
                property var cells: cellData
                readonly property var largest: [coarse1, coarse2, coarse3, coarse4][view.transitionSteps - 1]
                property var cells1: coarse1.wanted ? coarse1 : largest
                property var cells2: coarse2.wanted ? coarse2 : largest
                property var cells3: coarse3.wanted ? coarse3 : largest
                property var cells4: coarse4.wanted ? coarse4 : largest
                property var atlas: glyphs
                property var atlasLarge: largeGlyphs
                property var backdrop: view.snapshot ?? rawCopy
                property size resolution: Qt.size(width, height)
                property real cellPixels: view.cell * 2 * view.dpr
                property size gridSize: view.grid
                property size margin: Qt.size(-stage.x / view.cell, -stage.y / (view.cell * 2))
                property real invColumns: 1 / view.columns
                property real tileInset: view.tileInset
                property real levels: view.levels
                property real inverted: view.inverted ? 1 : 0
                property real scanlines: view.config.Scanlines ? 1 : 0
                property color accent: view.config.ColorMode > 0 ? view.vivid(view.config.Foreground) : "transparent"
                property real progress: view.transitionProgress
                property real elapsed: view.transitionElapsed
                property real outgoing: 0
                Binding on outgoing {
                    value: view.transitionReverse ? 1 : 0
                    when: !view.waitingForBackdrop
                    restoreMode: Binding.RestoreNone
                }
                property real seed: view.transitionSeed % 97

                // The normal wallpaper. Only a video changes meanwhile.
                ShaderEffectSource {
                    id: rawCopy
                    visible: false
                    sourceItem: !transitionEffect.usesRaw ? null
                        : view.video && !view.transitionFromSource ? sourceFrame : rawLoader
                    sourceRect: sourceItem === rawLoader ? Qt.rect(stage.x, stage.y, stage.width, stage.height)
                                                         : Qt.rect(0, 0, 0, 0)
                    live: view.video && !view.transitionFromSource
                    smooth: true
                }
                Connections {
                    target: view
                    function onTransitionAnimatingChanged() {
                        if (view.transitionAnimating && transitionEffect.usesRaw)
                            rawCopy.scheduleUpdate()
                    }
                }

                // The strip at its baked size, so oversized characters stay sharp.
                Image {
                    id: largeGlyphs
                    visible: false
                    smooth: true
                    mipmap: true
                    source: transitionEffect.style.large ? "../assets/" + view.rampName + ".png" : ""
                }
                function wants(power: int): bool {
                    return power === steps ? style.coarse > 0 : power < steps && style.coarse > 1
                }
                CoarseCells { id: coarse1; power: 1; wanted: transitionEffect.wants(1) }
                CoarseCells { id: coarse2; power: 2; wanted: transitionEffect.wants(2) }
                CoarseCells { id: coarse3; power: 3; wanted: transitionEffect.wants(3) }
                CoarseCells { id: coarse4; power: 4; wanted: transitionEffect.wants(4) }

                fragmentShader: "shaders/transition_" + style.shader + ".frag.qsb"
            }
        }
    }
}
