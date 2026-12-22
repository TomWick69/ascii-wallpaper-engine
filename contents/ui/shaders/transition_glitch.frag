#version 440
#extension GL_GOOGLE_include_directive : enable
#include "transition.glsl"

vec3 either(vec2 grid, bool fresh) {
    return fresh ? after(grid) : before(grid);
}

// The tape loses tracking: torn bands, split colors and static, until the new
// picture locks in.
vec3 transition(vec2 grid, float t) {
    float tick = floor(elapsed * 13.0);
    float power = smoothstep(0.0, 0.30, t) * (1.0 - smoothstep(0.70, 0.97, t));
    // Come in bursts instead of a steady buzz.
    power *= 0.55 + 0.45 * step(0.35, hash12(vec2(tick * 0.77, seed)));

    // The picture loses its vertical hold for a moment.
    float hold = (t - 0.5) / 0.045;
    float roll = abs(hold) < 3.0 ? exp(-hold * hold) : 0.0;
    float y = mod(grid.y + floor(gridSize.y * 0.35 * roll), gridSize.y);

    // Bands jump sideways and flip between the pictures.
    float band = floor(y / 3.0);
    float slab = floor(y / 11.0 + 3.0 * hash12(vec2(tick, seed)));
    float jump = 0.0;
    if (hash12(vec2(band * 1.9, tick + 3.0)) > 1.0 - 0.55 * power)
        jump += 0.16 * (hash12(vec2(band, tick + seed)) - 0.5);
    bool torn = hash12(vec2(slab * 2.3, tick + 9.0)) > 1.0 - 0.50 * power;
    if (torn)
        jump += 0.34 * (hash12(vec2(slab, tick * 1.3 + seed)) - 0.5);
    vec2 source = vec2(mod(grid.x + floor(jump * power * gridSize.x), gridSize.x), y);
    float slow = floor(elapsed * 7.0);
    float vote = 0.55 * hash12(vec2(slab * 1.7, slow + seed))
                 + 0.45 * hash12(floor(source / vec2(22.0, 4.0)) + vec2(slow * 1.9, seed));
    bool fresh = vote < mix(-0.02, 1.02, smoothstep(0.26, 0.74, t));
    vec3 color = either(source, fresh);

    // Torn slabs also lose color alignment, and everything does while it rolls.
    float split = power * (torn ? 0.6 + 1.8 * hash12(vec2(tick, seed + 2.0)) : 2.0 * roll);
    if (split > 0.1) {
        color.r = either(vec2(mod(source.x + split, gridSize.x), y), fresh).r;
        color.b = either(vec2(mod(source.x - split, gridSize.x), y), fresh).b;
    }
    if (power <= 0.0)
        return color;

    // Static in blocks, and a bright tracking bar wandering up the screen.
    vec2 cell = floor(grid);
    float line = floor(cell.y / 2.0);
    float wide = 7.0 + 26.0 * hash12(vec2(line, tick * 0.7 + seed));
    float block = hash12(vec2(floor(cell.x / wide), line) + vec2(tick * 2.7, seed));
    float bar = fract(grid.y / gridSize.y + elapsed * 0.62 + 0.3);
    float track = smoothstep(0.0, 0.03, bar) * smoothstep(0.13, 0.09, bar) * smoothstep(0.02, 0.2, power);
    bool noisy = block > 1.0 - 0.06 * power;
    if (noisy || track > 0.0) {
        float ink = glyph(grid - cell, anyGlyph(cell, tick), 1.0);
        if (noisy)
            color = mix(color * 0.25, glowColor(block > 1.0 - 0.02 * power ? vec3(1.0, 0.10, 0.45) : vec3(0.10, 0.85, 1.0)), 0.85 * ink);
        if (hash12(vec2(cell.y, tick)) > 0.25)
            color = mix(color, vec3(0.03) + 0.75 * ink * step(0.45, hash12(cell + vec2(tick * 5.3, seed))), 0.75 * track);
    }
    color *= 1.0 - 0.22 * power * step(1.0, mod(floor(pixelRow()), 3.0));
    return color;
}
