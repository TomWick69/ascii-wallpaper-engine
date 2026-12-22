#version 440
#extension GL_GOOGLE_include_directive : enable
#include "transition.glsl"

// Black body colors, close enough: dark red, orange, yellow, white.
vec3 fire(float heat) {
    float square = heat * heat;
    vec3 color = min(vec3(1.6 * heat, 0.95 * square, 0.75 * square * square), vec3(2.0));
    float glow = heat + square;
    return mix(color, accent.rgb * accent.rgb * min(glow, 1.0) + 0.35 * max(glow - 1.0, 0.0), accent.a);
}

// When the fire reaches a spot. It climbs from the bottom with ragged tongues.
float ignition(vec2 grid) {
    vec2 p = toSquare(grid);
    float ragged = 0.66 * valueNoise(p * vec2(3.4, 1.7) + seed) + 0.34 * valueNoise(p * vec2(8.5, 3.6) + seed + 19.0);
    float lick = valueNoise(vec2(p.x * 11.0 + seed, p.y * 4.0 + elapsed * 3.4)) - 0.5;
    return 0.03 + 0.70 * (0.66 * (1.0 - grid.y / gridSize.y) + 0.34 * smoothstep(0.15, 0.85, ragged)) + 0.035 * lick;
}

// The old picture chars and burns away in glowing characters, and the new one
// cools down from the embers.
vec3 transition(vec2 grid, float t) {
    const float LIFE = 0.26;
    float near = (t - ignition(grid)) / LIFE;
    if (near < -0.95)
        return before(grid);
    if (near > 1.2)
        return after(grid);

    // At the front whole cells catch fire, elsewhere the difference is invisible.
    vec2 cell = floor(grid);
    float age = near;
    if (abs(near) < 0.25)
        age = mix((t - ignition(cell + 0.5)) / LIFE, near, smoothstep(0.17, 0.25, abs(near)));

    vec3 color;
    if (age < 0.0) {
        float flicker = 0.75 + 0.5 * valueNoise(vec2(elapsed * 11.0, grid.x * 0.05));
        color = before(grid) * mix(vec3(1.0), vec3(0.10, 0.045, 0.02), smoothstep(-0.38, -0.02, near));
        color += flicker * (vec3(0.28, 0.084, 0.014) * (1.0 - accent.a) * exp(near * 7.0)
                            + 0.35 * fire(0.55) * exp(near * 16.0));
    } else {
        float heat = exp(-3.6 * age);
        float tick = floor(elapsed * 18.0 + 9.0 * hash12(cell + seed));
        // What rises from the ashes still glows for a moment.
        float settle = smoothstep(0.16, 0.62, age + 0.16 * (hash12(cell * 1.3 + seed) - 0.5));
        color = vec3(0.0);
        if (settle < 1.0) {
            float wild = hash12(cell + vec2(tick, seed));
            float ink = glyph(grid - cell, anyGlyph(cell, tick), 1.0);
            color = mix(0.8 * fire(0.55 * heat), 1.3 * fire(heat * (0.95 + 0.4 * wild)), ink);
        }
        if (settle > 0.0) {
            vec3 fresh = after(grid, 1.0 - smoothstep(0.35, 0.75, age), 0.0, 1.0);
            float body = dot(fresh, vec3(0.35, 0.5, 0.15));
            fresh = mix(fire(0.25 + 0.9 * body) * (0.25 + body), fresh, smoothstep(0.25, 1.0, age));
            color = mix(color, fresh, settle);
        }
    }

    // Sparks drift up from the flames.
    float reach = smoothstep(-0.95, -0.10, near) * smoothstep(0.75, 0.05, near);
    if (reach > 0.0) {
        for (int i = 0; i < 2; ++i) {
            float layer = float(i);
            vec2 p = grid + layer * 37.0;
            p += vec2(1.6 * sin(elapsed * 2.1 + grid.y * 0.13 + layer * 2.0), elapsed * (19.0 + 11.0 * layer));
            vec2 home = floor(p / vec2(6.0, 5.0));
            float luck = hash12(home + seed + layer);
            if (luck > 0.78) {
                vec2 off = p - home * vec2(6.0, 5.0) - vec2(1.0 + 4.0 * fract(luck * 91.7), 1.0 + 3.0 * fract(luck * 57.3));
                float glint = 0.6 + 0.4 * sin(elapsed * 23.0 + luck * 40.0);
                color += fire(0.80) * 2.2 * reach * reach * glint * exp(-7.0 * off.x * off.x - 13.0 * off.y * off.y);
            }
        }
    }
    return color;
}
