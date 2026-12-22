#version 440
#extension GL_GOOGLE_include_directive : enable
#define LARGE_GLYPHS
#include "transition.glsl"

const float COLLAPSE = 0.54;

vec2 turned(vec2 p, float angle) {
    float s = sin(angle);
    float c = cos(angle);
    return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Faint characters twinkling in the dark.
vec3 stars(vec2 grid) {
    vec2 cell = floor(grid);
    float luck = hash12(cell + seed * 3.1);
    if (luck < 0.972)
        return vec3(0.0);
    float twinkle = 0.55 + 0.45 * sin(elapsed * 5.0 + luck * 900.0);
    return vec3(0.28, 0.31, 0.40) * twinkle * glyph(grid - cell, 1.0 + floor(fract(luck * 77.0) * min(4.0, levels - 1.0)), 1.0);
}

// The old picture spirals into the hole until only a spark is left.
vec3 collapse(vec2 grid, vec2 p, float r, float far, vec3 hot, float s) {
    float size = 0.30 * easeOut(s * 1.7) * (1.0 - smoothstep(0.86, 1.0, s));
    vec3 color = vec3(0.0);
    if (r > size * 0.97) {
        // Matter spirals into a sink: r0^2 = r^2 + swallowed area.
        float origin = sqrt(r * r + far * far * 1.15 * pow(smoothstep(0.02, 0.95, s), 2.2));
        vec2 source = fromSquare(turned(p / max(r, 1e-3), 1.5 * log(origin / max(r, 0.02))) * origin);
        color = offScreen(source) ? stars(grid) : before(source);

        if (r < size * 3.4) {
            // Falling matter heats up and dims towards the horizon.
            float body = dot(color, vec3(0.3, 0.5, 0.2));
            color = mix(color, hot * (0.08 + 1.7 * body), 0.75 * smoothstep(size * 3.4, size, r));
        }
        if (r > size && r < size * 2.5 && size > 0.005) {
            // The accretion disc: letters racing around the hole.
            float ring = smoothstep(size * 2.5, size * 1.25, r) * smoothstep(size, size * 1.12, r);
            float lap = atan(p.y, p.x) / (2.0 * PI) + 0.5;
            float height = log(r / size) * 9.0;
            float lane = floor(height);
            float around = 26.0 + 8.0 * lane;
            float along = lap * around + elapsed * (9.0 - 1.1 * lane) + 5.0 * hash12(vec2(lane, seed));
            vec2 cell = vec2(mod(floor(along), around), lane);
            float ink = glyph(vec2(fract(along), height - lane), anyGlyph(cell, floor(elapsed * 6.0)), 1.0 + 8.0 * size);
            color += hot * ring * (1.0 + 0.65 * sin(lap * 2.0 * PI + 0.6)) * (0.10 + 0.9 * ink * hash12(cell + seed));
        }
        color *= smoothstep(size * 0.97, size * 1.03, r);
    }
    color += (hot * 1.2 + 0.35) * exp(-abs(r - size * 1.05) * 55.0) * smoothstep(0.0, 0.05, size);
    float spark = smoothstep(0.84, 1.0, s);
    if (spark > 0.0) {
        color *= 1.0 - smoothstep(0.9, 1.0, s) * smoothstep(0.0, 0.2, r);
        color += (0.6 + hot) * spark * exp(-r * mix(30.0, 9.0, spark));
    }
    return color;
}

// Then the new one bursts out of it, still spinning.
vec3 burst(vec2 grid, vec2 p, float r, float far, vec3 hot, float s) {
    float rest = 1.0 - s;
    float front = far * 1.25 * easeOut(s * 1.15);
    float inside = clamp(r / max(front, 1e-3), 0.02, 1.0);
    vec3 color;
    if (r < front) {
        float squeeze = pow(inside, 0.75 * rest * rest);
        float young = rest * (1.0 - smoothstep(0.05, 0.55, front - r));
        vec2 source = fromSquare(turned(p, 1.9 * rest * rest * rest * (1.0 - inside)) * squeeze);
        color = after(source, 0.8 * young, young, 1.0 / squeeze);
    } else {
        color = stars(grid);
    }
    float heat = exp(-abs(front - r) * mix(9.0, 24.0, s)) * (1.0 - smoothstep(0.55, 0.95, s));
    color = color * (1.0 + 1.2 * heat) + (hot + 0.25) * 0.9 * heat;
    return color + (0.6 + hot) * 1.4 * exp(-r * 2.2 - s * 11.0);
}

// A black hole swallows the old picture, collapses, and the new one bursts out.
vec3 transition(vec2 grid, float t) {
    vec2 p = toSquare(grid);
    float r = length(p);
    float far = length(vec2(gridSize.x * 0.5 / gridSize.y, 1.0));
    vec3 hot = glowColor(vec3(1.0, 0.62, 0.28));
    return t < COLLAPSE ? collapse(grid, p, r, far, hot, t / COLLAPSE)
                        : burst(grid, p, r, far, hot, (t - COLLAPSE) / (1.0 - COLLAPSE));
}
