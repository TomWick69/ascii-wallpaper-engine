pragma ComponentBehavior: Bound
import QtQuick

// Water simulation behind the pond wake. One small feedback texture holds the
// waves, another the glyphs pushed aside by the pointer. Both advance once per
// motion tick by the time that really passed, so the wake looks the same at
// any frame limit. Everything detaches when the last ripple dies.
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
    property var pendingDrop: null

    readonly property real waveSpeed: 190 // px/s
    // The solver is stable while a wave crosses less than one texel per tick.
    readonly property real pitch: Math.max(5, waveSpeed * intervalMs / 1000 / 0.8)
    readonly property real pitchX: viewport.width / textureSize.width
    readonly property real cellWidth: viewport.width / Math.max(1, grid.width)
    readonly property real cellHeight: viewport.height / Math.max(1, grid.height)
    readonly property real tempo: Math.sqrt(1.8 / duration)
    readonly property real springDecay: 5.6 * tempo
    readonly property real springFreq: 8.4 * tempo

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
        pendingDrop = null
        inFlight = false
        deadline = 0
    }

    // Queue a droplet. The next tick puts it in the water.
    function drop(position) {
        if (tracking)
            pendingDrop = position
    }

    onGridChanged: reset()
    onTextureSizeChanged: reset()
    onTrackingChanged: reset()

    // Waves travel at most one texel per tick. Keep the expensive neighboring
    // glyph lookup inside the region they can have reached, plus a margin.
    function expandBounds(points, pad: real) {
        const step = Math.ceil(pitch) + 1
        let left = bounds.x - step
        let top = bounds.y - step
        let right = bounds.z + step
        let bottom = bounds.w + step
        if (solver.restart) {
            left = top = Infinity
            right = bottom = -Infinity
        }
        for (const point of points) {
            left = Math.min(left, point.x - pad)
            top = Math.min(top, point.y - pad)
            right = Math.max(right, point.x + pad)
            bottom = Math.max(bottom, point.y + pad)
        }
        left = Math.max(0, left)
        top = Math.max(0, top)
        right = Math.min(viewport.width, right)
        bottom = Math.min(viewport.height, bottom)
        if (left === bounds.x && top === bounds.y && right === bounds.z && bottom === bounds.w)
            return
        bounds = Qt.vector4d(left, top, right, bottom)
        const margin = Math.max(cellHeight, pitch) + 1
        simBounds = Qt.vector4d(left - margin, top - margin, right + margin, bottom + margin)
    }

    function advance(position, now: double) {
        // Don't overwrite a stroke if the render thread is still preparing
        // the previous frame. The next sample sweeps the remaining distance.
        if (inFlight && now < deadline)
            return
        const start = previous
        const splash = pendingDrop
        previous = position
        pendingDrop = null
        const moved = start && position && (start.x !== position.x || start.y !== position.y)
        solver.restart = now >= deadline ? 1 : 0
        if (moved || splash) {
            deadline = now + duration * 1000
        } else if (now >= deadline) {
            deadline = 0
            return
        }

        // Both the brush and the droplet need a few texels to stay round.
        const brush = Math.max(radius, 1.6 * cellHeight, 2.2 * pitch)
        const points = moved ? [start, position] : []
        if (splash)
            points.push(splash)
        expandBounds(points, brush + 2 * (pitch + cellHeight))
        fade = smoothstep(0, 0.5, (deadline - now) / (duration * 1000))

        const dt = (solver.restart ? intervalMs : Math.max(1, Math.min(250, now - lastStep))) / 1000
        lastStep = now
        // After a hiccup let the water lag briefly instead of blowing up.
        const waveDt = Math.min(dt, 0.9 * pitchX / waveSpeed)
        solver.wave = Qt.vector4d(waveDt * Math.pow(waveSpeed / pitchX, 2), waveDt,
                                  Math.exp(-3.2 * waveDt / duration), 1 - Math.exp(-1.6 * waveDt))
        solver.drop = splash ? Qt.vector4d(splash.x, splash.y, brush * 1.5, 2.0)
                             : Qt.vector4d(0, 0, 1, 0)

        if (moved) {
            const dx = position.x - start.x
            const dy = position.y - start.y
            const travel = Math.hypot(dx, dy)
            const speed = travel / dt
            const contact = smoothstep(0, 140, speed)
            solver.stroke = Qt.vector4d(start.x, start.y, dx, dy)
            solver.strokeData = Qt.vector4d(1 / (travel * travel),
                                            contact * (0.55 + 0.45 * smoothstep(100, 900, speed)),
                                            1 - Math.exp(-dt / 0.028), 0)

            // Push along the stroke's normal. Lengths are in cells, so glyphs
            // stay within reach of their neighbors in every direction.
            const tx = dx / travel
            const ty = dy / travel
            const ax = -ty / cellWidth
            const ay = tx / cellHeight
            const force = (0.6 + 0.25 * smoothstep(60, 900, speed)) / Math.hypot(ax, ay)
            springs.stroke = Qt.vector4d(start.x, start.y, tx, ty)
            springs.strokeParams = Qt.vector4d(travel, brush, brush * 0.16,
                                               contact * (1 - Math.exp(-dt / 0.03)))
            springs.strokePush = Qt.vector4d(ax * force, ay * force, tx * 0.16, ty * 0.08)
        } else {
            solver.strokeData = Qt.vector4d(0, 0, 0, 0)
            springs.strokeParams = Qt.vector4d(0, 1, 1, 0)
        }

        // Exact damped spring step, stable even when the limiter skips frames.
        const attenuation = Math.exp(-springDecay * dt)
        const c = attenuation * Math.cos(springFreq * dt)
        const s = attenuation * Math.sin(springFreq * dt) / springFreq
        springs.spring = Qt.vector4d(c + springDecay * s, s,
                                     -(springFreq * springFreq + springDecay * springDecay) * s,
                                     c - springDecay * s)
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
        property real brushRadius: Math.max(pond.radius, 1.6 * pond.cellHeight, 2.2 * pond.pitch)
        property real restart: 1
        property vector4d wave
        property vector4d stroke
        property vector4d strokeData
        property vector4d drop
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
        property var water: pond
        property size resolution: pond.viewport
        property size invGridSize: Qt.size(1 / Math.max(1, pond.grid.width),
                                           1 / Math.max(1, pond.grid.height))
        // Equal on-screen movement in both directions, scaled to the brush.
        property size sway: Qt.size(0.32 * pond.cellHeight / pond.cellWidth, 0.32)
        property vector4d pondBounds: pond.simBounds
        fragmentShader: "shaders/reach.frag.qsb"
    }
}
