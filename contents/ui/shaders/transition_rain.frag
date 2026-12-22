#version 440
#extension GL_GOOGLE_include_directive : enable
#define LARGE_GLYPHS
#include "transition.glsl"

// When a column's drop starts and how far its glowing trail reaches.
vec3 column(float x, float unit) {
    float lane = hash12(vec2(x * 1.7, seed));
    float trail = (9.0 + 13.0 * hash12(vec2(x, seed + 5.0))) * unit;
    return vec3(0.04 + 0.27 * valueNoise(vec2(x * 0.13, seed)) + 0.10 * lane, 0.50 + 0.07 * lane, trail);
}

// The row of its tip, or far above the screen while it waits.
float tipRow(vec3 drop, float t, float rows) {
    float fall = clamp((t - drop.x) / drop.y, 0.0, 1.0);
    return fall > 0.0 ? floor(mix(-2.0, rows + 1.6 * drop.z + 2.0, fall)) : -1000.0;
}

// Digital rain: columns of characters pour down, glowing at the tip, and leave
// the new picture behind.
vec3 transition(vec2 grid, float t) {
    // Keep the drops legible on very fine grids.
    float scale = exp2(max(0.0, steps - 2.0));
    vec2 scaled = grid / scale;
    vec2 cell = floor(scaled);
    vec2 local = scaled - cell;
    float rows = gridSize.y / scale;
    float unit = rows / 67.0;

    vec3 drop = column(cell.x, unit);
    float behind = tipRow(drop, t, rows) - cell.y;
    if (behind > 1.7 * drop.z + 3.0)
        return after(grid);

    vec3 green = glowColor(vec3(0.10, 1.0, 0.28));
    float ink = glyph(local, anyGlyph(cell, floor(elapsed * 9.0 + 7.0 * hash12(cell + seed))), scale);
    vec3 color;
    if (behind >= 0.0) {
        float heat = exp(-behind / (0.42 * drop.z));
        float settle = smoothstep(0.25, 1.5, behind / drop.z + 0.3 * (hash12(cell + seed) - 0.5));
        color = green * 0.012 + ink * (0.10 + 1.25 * heat) * mix(green, vec3(1.0), exp(-0.9 * behind));
        if (settle > 0.0)
            color = mix(color, after(grid), settle) + green * 0.25 * heat * settle * ink;
    } else {
        // A few early drops only darken what they pass.
        color = before(grid) * (1.0 - 0.45 * smoothstep(0.0, 0.3, t));
        for (int i = 0; i < 2; ++i) {
            float lane = hash12(vec2(cell.x, seed + 31.0 * float(i)));
            float past = floor((t * (180.0 + 144.0 * lane) - lane * 190.0) * unit) - cell.y;
            if (past >= 0.0 && past < 45.0 * unit) {
                float trail = exp(-past / (7.0 * unit));
                color *= 1.0 - 0.75 * trail;
                color += ink * trail * 0.8 * mix(green, vec3(1.0), 0.75 * exp(-1.3 * past));
            }
        }
    }

    // The tips light up their surroundings: this column and the closer neighbor.
    float side = local.x < 0.5 ? -1.0 : 1.0;
    vec2 off = vec2(local.x - 0.5, 2.0 * (local.y - 0.5 - behind));
    float glow = abs(off.y) < 6.0 ? exp(-0.45 * dot(off, off)) : 0.0;
    off = vec2(off.x - side, 2.0 * (scaled.y - 0.5 - tipRow(column(cell.x + side, unit), t, rows)));
    glow += abs(off.y) < 6.0 ? exp(-0.45 * dot(off, off)) : 0.0;
    return color + green * 0.38 * glow;
}
