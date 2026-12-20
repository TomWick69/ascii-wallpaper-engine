import QtQuick

// A small feedback texture advances once per motion tick. Detach the solver
// when the last wave dies so an idle image needs no animation or wave buffers.
ShaderEffectSource {
    id: pond
    required property bool tracking
    required property size grid
    required property size viewport
    required property int intervalMs
    required property real radius
    required property real duration

    readonly property alias offsets: drift
    readonly property bool active: deadline > 0
    property double lastStep: 0
    property bool inFlight: false
    property vector4d bounds
    property real fade: 0
    property double deadline: 0
    property var previous: null
    // Keep wave speed near 160 px/s at typical refresh rates and sample
    // even the smallest brush across at least three grid intervals per radius.
    readonly property real pitch: Math.max(4, Math.min(12, intervalMs / 4, radius / 3))

    visible: false
    live: false
    recursive: true
    smooth: true
    hideSource: true
    format: ShaderEffectSource.RGBA16F
    textureSize: Qt.size(Math.max(1, Math.round(viewport.width / pitch)),
                         Math.max(1, Math.round(viewport.height / pitch)))
    sourceItem: active ? solver : null

    function breakStroke() {
        previous = null
    }

    function reset() {
        breakStroke()
        inFlight = false
        deadline = 0
    }

    onGridChanged: reset()
    onTextureSizeChanged: reset()
    onTrackingChanged: reset()

    // The wave stencil reaches at most one more texel each tick. Keep the
    // expensive neighboring-glyph lookup inside that region, plus a margin.
    function expandBounds(start, end) {
        const reach = Math.ceil(pitch) + 1
        let left = bounds.x - reach
        let top = bounds.y - reach
        let right = bounds.z + reach
        let bottom = bounds.w + reach
        if (end) {
            const cellHeight = viewport.height / grid.height
            const pad = Math.max(radius, 1.6 * cellHeight) + 2 * (reach + cellHeight)
            if (solver.restart) {
                left = right = start.x
                top = bottom = start.y
            }
            left = Math.min(left, start.x - pad, end.x - pad)
            top = Math.min(top, start.y - pad, end.y - pad)
            right = Math.max(right, start.x + pad, end.x + pad)
            bottom = Math.max(bottom, start.y + pad, end.y + pad)
        }
        bounds = Qt.vector4d(Math.max(0, left), Math.max(0, top),
                             Math.min(viewport.width, right), Math.min(viewport.height, bottom))
    }

    function advance(position, now) {
        // Don't overwrite a stroke if the render thread is still preparing
        // the previous frame. The next sample sweeps the remaining distance.
        if (inFlight && now < deadline)
            return
        const start = previous
        previous = position
        const moved = start && position && (start.x !== position.x || start.y !== position.y)
        solver.restart = now >= deadline ? 1 : 0
        if (moved) {
            solver.stroke = Qt.vector4d(start.x, start.y, position.x, position.y)
            deadline = now + duration * 1000
        } else if (now >= deadline) {
            deadline = 0
            return
        } else {
            solver.stroke = Qt.vector4d(0, 0, 0, 0)
        }
        expandBounds(start, moved ? position : null)
        fade = Math.min(1, (deadline - now) / (duration * 250))
        const dt = (solver.restart ? intervalMs : Math.max(1, Math.min(250, now - lastStep))) / 1000
        lastStep = now
        springs.speed = moved ? Math.hypot(position.x - start.x, position.y - start.y) / dt : 0

        // Exact damped spring step. Compute these coefficients once per tick,
        // keeping the rebound stable even when the frame limiter skips frames.
        const tempo = Math.sqrt(1.8 / duration)
        const decay = 7.3 * tempo
        const frequency = 9.1 * tempo
        const attenuation = Math.exp(-decay * dt)
        const c = attenuation * Math.cos(frequency * dt)
        const s = attenuation * Math.sin(frequency * dt) / frequency
        springs.spring = Qt.vector4d(c + decay * s, s,
                                    -(frequency * frequency + decay * decay) * s, c - decay * s)
        inFlight = true
        scheduleUpdate()
        drift.scheduleUpdate()
    }

    ShaderEffect {
        id: solver
        width: pond.textureSize.width
        height: pond.textureSize.height
        blending: false
        property var history: pond
        property size resolution: pond.viewport
        property size texel: Qt.size(1 / width, 1 / height)
        property real brushRadius: pond.radius
        property real damping: Math.exp(-3 * pond.intervalMs / (pond.duration * 1000))
        property real restart: 1
        property vector4d stroke
        fragmentShader: "shaders/pond.frag.qsb"
    }

    ShaderEffectSource {
        id: drift
        visible: false
        live: false
        recursive: true
        smooth: false
        hideSource: true
        format: ShaderEffectSource.RGBA16F
        textureSize: pond.grid
        sourceItem: pond.active ? springs : null
        onScheduledUpdateCompleted: pond.inFlight = false
    }

    ShaderEffect {
        id: springs
        width: pond.grid.width
        height: pond.grid.height
        blending: false
        property var history: drift
        property var water: pond
        property size resolution: pond.viewport
        property size gridSize: pond.grid
        property real brushRadius: pond.radius
        property real restart: solver.restart
        property vector4d stroke: solver.stroke
        property vector4d spring
        property real speed: 0
        fragmentShader: "shaders/drift.frag.qsb"
    }
}
