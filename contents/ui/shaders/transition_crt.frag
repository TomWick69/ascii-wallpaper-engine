#version 440
#extension GL_GOOGLE_include_directive : enable
#include "transition.glsl"

// An old tube switches off: the picture collapses to a line, then to a dot.
// It comes back on with the new one, a bit wobbly at first.
vec3 transition(vec2 grid, float t) {
    if (t > 0.97)
        return after(grid);
    vec2 p = toSquare(grid);
    float wide = gridSize.x * 0.5 / gridSize.y;
    bool off = t < 0.5;
    float high;
    float across;
    if (off) {
        high = mix(1.0, 0.004, easeInOut(t / 0.26));
        across = max(1.0 - easeInOut((t - 0.21) / 0.18), 1e-3);
    } else {
        across = max(easeOut((t - 0.50) / 0.13), 1e-3);
        // Swing slightly past full height and back.
        float open = clamp((t - 0.58) / 0.30, 0.0, 1.0);
        high = max(0.004, 1.0 - 0.996 * exp(-5.5 * open) * cos(open * 9.0) * (1.0 - open));
    }

    // The same electrons on less glass: thinner means brighter.
    float focus = clamp((1.0 / high - 1.0) * 0.05, 0.0, 1.0);
    vec3 beam = glowColor(vec3(0.80, 0.93, 1.0));
    vec3 color = vec3(0.0);
    if (abs(p.y) < high * 1.01 && abs(p.x) < across * wide * 1.12) {
        // The glass bulges while the picture is unstable.
        float unstable = off ? smoothstep(0.0, 0.2, t) : 1.0 - smoothstep(0.72, 0.96, t);
        vec2 q = p / vec2(across, high);
        q *= 1.0 + 0.05 * unstable * (1.0 - focus) * dot(q, q) / (1.0 + wide * wide);
        // Horizontal sync is still settling after switching on.
        float wobble = off ? 0.0 : 1.0 - smoothstep(0.60, 0.88, t);
        if (wobble > 0.0)
            q.x += 0.10 * wobble * wobble * sin(q.y * 9.0 + elapsed * 31.0) * exp(-2.0 * abs(q.y));
        if (abs(q.x) < wide && abs(q.y) < 1.0) {
            color = beam * 1.5;
            if (focus < 1.0)
                color = mix((off ? before(fromSquare(q)) : after(fromSquare(q))) * (1.0 + 2.2 * focus), color, 0.92 * focus);
            wobble *= 1.0 - focus;
            if (wobble > 0.0) {
                vec2 cell = floor(grid);
                float tick = floor(elapsed * 24.0);
                float snow = hash12(cell + vec2(tick, seed));
                color = color * (1.0 - 0.45 * wobble) + beam * 0.55 * wobble * snow * snow * glyph(grid - cell, anyGlyph(cell, tick), 1.0);
            }
            color *= 1.0 - 0.30 * unstable * (0.5 + 0.5 * cos(pixelRow() * 2.0 * PI / 3.0));
        }
    }

    // Glow of the line and the lingering dot. It fades as the picture opens,
    // so the whole screen never flashes.
    float lit = smoothstep(0.35, 0.02, high) * (off ? 1.0 - smoothstep(0.38, 0.49, t) : smoothstep(0.50, 0.52, t));
    if (lit > 0.0) {
        vec2 apart = max(vec2(0.0), abs(p) - vec2(across * wide, high));
        color += beam * lit * (0.9 * exp(-length(apart * vec2(1.3, 1.0)) * 60.0) + 0.28 * exp(-length(apart * vec2(1.0, 1.6)) * 8.0));
    }
    return color;
}
