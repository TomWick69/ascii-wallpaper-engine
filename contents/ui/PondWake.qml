pragma ComponentBehavior: Bound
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

    readonly property alias offsets: reach
    readonly property bool active: deadline > 0
    property double lastStep: 0
    property bool inFlight: false
    property vector4d bounds
    property vector4d simBounds
    property real fade: 0
    property double deadline: 0
    property var previous: null
    // Keep wave speed near 160 px/s at typical refresh rates and sample
    // even the smallest brush across at least three grid intervals per radius.
    readonly property real pitch: Math.max(4, Math.min(12, intervalMs / 4, radius / 3))
    readonly property size invGridSize: Qt.size(1 / Math.max(1, grid.width),
                                                1 / Math.max(1, grid.height))
    readonly property real tempo: Math.sqrt(1.8 / duration)
    readonly property real springDecay: 7.3 * tempo
    readonly property real springFreq: 9.1 * tempo
    readonly property real springOmega2: -(springFreq * springFreq + springDecay * springDecay)
    readonly property size brushData: Qt.size(radius * radius, 1 / Math.max(1, radius * radius))

    visible: false
    live: false
    recursive: true
    smooth: true
    hideSource: true
    format: ShaderEffectSource.RGBA16F
    textureSize: Qt.size(Math.max(1, Math.round(viewport.width / pitch)),
                         Math.max(1, Math.round(viewport.height / pitch)))
    sourceItem: active ? solver : null

    function smoothstep(edge0: real, edge1: real, x: real): real {
        const t = Math.max(0, Math.min(1, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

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
        if (!solver.restart && bounds.x <= 0 && bounds.y <= 0
                && bounds.z >= viewport.width && bounds.w >= viewport.height)
            return
        const stepReach = Math.ceil(pitch) + 1
        const cellHeight = viewport.height / Math.max(1, grid.height)
        let left = bounds.x - stepReach
        let top = bounds.y - stepReach
        let right = bounds.z + stepReach
        let bottom = bounds.w + stepReach
        if (end) {
            const pad = Math.max(radius, 1.6 * cellHeight) + 2 * (stepReach + cellHeight)
            if (solver.restart) {
                left = right = start.x
                top = bottom = start.y
            }
            left = Math.min(left, start.x - pad, end.x - pad)
            top = Math.min(top, start.y - pad, end.y - pad)
            right = Math.max(right, start.x + pad, end.x + pad)
            bottom = Math.max(bottom, start.y + pad, end.y + pad)
        }
        const bl = Math.max(0, left)
        const bt = Math.max(0, top)
        const br = Math.min(viewport.width, right)
        const bb = Math.min(viewport.height, bottom)
        bounds = Qt.vector4d(bl, bt, br, bb)
        const margin = Math.max(cellHeight, pitch) + 1
        simBounds = Qt.vector4d(Math.max(0, bl - margin), Math.max(0, bt - margin),
                                Math.min(viewport.width, br + margin),
                                Math.min(viewport.height, bb + margin))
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
            deadline = now + duration * 1000
        } else if (now >= deadline) {
            deadline = 0
            return
        }
        expandBounds(start, moved ? position : null)
        fade = Math.min(1, (deadline - now) / (duration * 250))
        const dt = (solver.restart ? intervalMs : Math.max(1, Math.min(250, now - lastStep))) / 1000
        lastStep = now

        if (moved) {
            const dx = position.x - start.x
            const dy = position.y - start.y
            const travel2 = dx * dx + dy * dy
            const travel = Math.sqrt(travel2)
            const speed = travel / dt
            const waveStepX = viewport.width / pond.textureSize.width
            solver.stroke = Qt.vector4d(start.x, start.y, position.x, position.y)
            solver.strokeData = Qt.vector4d(dx, dy, 1 / travel2, Math.min(1, travel / waveStepX))

            const tx = dx / travel
            const ty = dy / travel
            const pitchX = viewport.width / Math.max(1, grid.width)
            const pitchY = viewport.height / Math.max(1, grid.height)
            const ax = -ty / pitchX
            const ay = tx / pitchY
            const invAlen = 1 / Math.hypot(ax, ay)
            const pushR = Math.max(radius, 1.6 * pitchY)
            const force = 0.62 + 0.38 * smoothstep(30, 750, speed)
            const contact = smoothstep(0, 80, speed)
            springs.stroke = Qt.vector4d(start.x, start.y, tx, ty)
            springs.strokeParams = Qt.vector4d(travel, pushR, pushR * pushR, contact)
            springs.strokePush = Qt.vector4d(ax * invAlen * force, ay * invAlen * force,
                                             tx * 0.14 * force, ty * 0.14 * force)
        } else {
            if (solver.strokeData.z !== 0)
                solver.strokeData = Qt.vector4d(0, 0, 0, 0)
            if (springs.strokeParams.x !== 0)
                springs.strokeParams = Qt.vector4d(0, 0, 0, 0)
        }

        // Exact damped spring step. Compute these coefficients once per tick,
        // keeping the rebound stable even when the frame limiter skips frames.
        const attenuation = Math.exp(-springDecay * dt)
        const c = attenuation * Math.cos(springFreq * dt)
        const s = attenuation * Math.sin(springFreq * dt) / springFreq
        springs.spring = Qt.vector4d(c + springDecay * s, s,
                                     springOmega2 * s, c - springDecay * s)
        inFlight = true
        scheduleUpdate()
        driftBuffer.scheduleUpdate()
        reach.scheduleUpdate()
    }

    ShaderEffect {
        id: solver
        width: pond.textureSize.width
        height: pond.textureSize.height
        blending: false
        property var history: pond
        property size resolution: pond.viewport
        property size texel: Qt.size(1 / width, 1 / height)
        property size brushData: pond.brushData
        property real damping: Math.exp(-3 * pond.intervalMs / (pond.duration * 1000))
        property real restart: 1
        property vector4d stroke
        property vector4d strokeData
        property vector4d pondBounds: pond.simBounds
        fragmentShader: "shaders/pond.frag.qsb"
    }

    ShaderEffectSource {
        id: driftBuffer
        visible: false
        live: false
        recursive: true
        smooth: false
        hideSource: true
        format: ShaderEffectSource.RGBA16F
        textureSize: pond.grid
        sourceItem: pond.active ? springs : null
    }

    ShaderEffect {
        id: springs
        width: pond.grid.width
        height: pond.grid.height
        blending: false
        property var history: driftBuffer
        property var water: pond
        property size resolution: pond.viewport
        property real restart: solver.restart
        property vector4d stroke
        property vector4d strokeParams
        property vector4d strokePush
        property vector4d spring
        property vector4d pondBounds: pond.simBounds
        fragmentShader: "shaders/drift.frag.qsb"
    }

    ShaderEffectSource {
        id: reach
        visible: false
        live: false
        smooth: false
        hideSource: true
        format: ShaderEffectSource.RGBA16F
        textureSize: pond.grid
        sourceItem: pond.active ? packer : null
        onScheduledUpdateCompleted: pond.inFlight = false
    }

    ShaderEffect {
        id: packer
        width: pond.grid.width
        height: pond.grid.height
        blending: false
        property var drift: driftBuffer
        property size resolution: pond.viewport
        property size invGridSize: pond.invGridSize
        property vector4d pondBounds: pond.simBounds
        fragmentShader: "shaders/reach.frag.qsb"
    }
}
