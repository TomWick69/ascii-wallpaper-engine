#version 440
#extension GL_GOOGLE_include_directive : enable
#include "transition.glsl"

// A drop hits the middle of the screen. The wave bends both pictures and
// throws up glitter ahead of it, and the water calms down behind.
vec3 transition(vec2 grid, float t) {
    vec2 p = toSquare(grid);
    float dist = length(p);
    float front = (length(vec2(gridSize.x * 0.5 / gridSize.y, 1.0)) + 0.15) * pow(t / 0.80, 1.25);
    float behind = front - dist;
    if (behind < -0.35 && t > 0.16)
        return before(grid);
    float calm = 1.0 - smoothstep(0.55, 0.98, t);
    if (behind > 0.30 && calm <= 0.0)
        return after(grid);

    vec2 away = p / max(dist, 1e-3);
    float wave = behind > 0.0 ? sin(behind * 21.0) * exp(-2.6 * behind) * smoothstep(0.0, 0.05, behind)
                              : 0.5 * exp(behind * 26.0) * smoothstep(0.0, 0.03, dist);
    wave *= calm * smoothstep(0.0, 0.10, t);
    vec2 source = clamp(fromSquare(p - away * wave * 0.055), margin, gridSize - margin - 0.001);

    float edge = clamp(behind * gridSize.y * 0.7, 0.0, 1.0);
    vec3 color = vec3(0.0);
    if (edge > 0.0) {
        float young = 1.0 - smoothstep(0.02, 0.30, behind);
        color = edge * after(source, young, young, 1.0);
    }
    if (edge < 1.0)
        color += (1.0 - edge) * before(source);

    // Slopes facing the light brighten, the far side of a ripple darkens.
    float slope = wave * dot(away, vec2(-0.6, -0.8));
    color *= slope > 0.0 ? 1.0 + 1.6 * slope : 1.0 / (1.0 - 1.6 * slope);
    vec3 shine = glowColor(vec3(0.75, 0.88, 1.0));
    color += shine * (0.55 * calm + 0.1) * exp(-abs(behind) * 42.0) * smoothstep(1.0, 0.85, t);
    if (t < 0.16)
        color += shine * 0.9 * exp(-dist * dist * 60.0) * (1.0 - smoothstep(0.0, 0.16, t)) * smoothstep(0.0, 0.03, t);

    // Glitter rides on the wave.
    if (behind < 0.15 && behind > -0.30) {
        vec2 cell = floor(grid);
        float ahead = length(toSquare(cell + 0.5)) - front;
        float band = smoothstep(0.24, 0.0, ahead) * smoothstep(-0.10, 0.0, ahead);
        float tick = floor(elapsed * 14.0 + 6.0 * hash12(cell + seed));
        float glint = smoothstep(1.0 - 0.32 * band, 1.0, hash12(cell * 1.3 + vec2(tick * 3.1, seed))) * band;
        if (glint > 0.0)
            color += shine * 1.8 * glint * glyph(grid - cell, anyGlyph(cell, tick), 1.0);
    }
    return color;
}
