#version 440
#extension GL_GOOGLE_include_directive : enable
#include "transition.glsl"

const float SIZE = 0.235;

// Glowing hexagons spread from the middle. Each folds the old picture away and
// opens onto the new one.
vec3 transition(vec2 grid, float t) {
    // The closer center of two interleaved rectangular lattices.
    vec2 q = toSquare(grid) / SIZE;
    vec2 pitch = vec2(1.0, 1.7320508);
    vec2 a = mod(q, pitch) - 0.5 * pitch;
    vec2 b = mod(q - 0.5 * pitch, pitch) - 0.5 * pitch;
    vec2 local = dot(a, a) < dot(b, b) ? a : b;
    vec2 center = (q - local) * SIZE;

    float far = length(vec2(gridSize.x * 0.5 / gridSize.y, 1.0));
    float since = t - 0.50 * length(center) / far - 0.10 * hash12(floor(center * 40.0 + 0.5) + seed);
    if (since < -0.12)
        return before(grid);
    float age = since / 0.36;
    if (age >= 1.0)
        return after(grid);

    // Distance from the center, 0.5 at the flat sides.
    vec2 side = abs(local);
    float radius = max(side.x, dot(side, vec2(0.5, 0.8660254)));
    float closing = 1.0 - easeInOut(age / 0.48);
    float opening = easeOut((age - 0.42) / 0.50);
    vec3 color = vec3(0.004, 0.006, 0.010);
    // Both halves keep their place on screen and tilt a little in depth.
    if (radius < 0.5 * closing) {
        color = before(fromSquare(center + local * SIZE / mix(0.72, 1.0, closing))) * (0.25 + 0.75 * closing);
    } else if (radius < 0.5 * opening) {
        float zoom = mix(0.80, 1.0, opening);
        color = after(fromSquare(center + local * SIZE * zoom), 1.0 - opening, 1.0 - opening, 1.0 / zoom);
    }

    // Outlines glow in the colors of the new picture.
    vec3 own = fetchCell(floor(clamp(fromSquare(center), vec2(0.0), gridSize - 1.0)), 0.0, 0.0).rgb;
    own = own * own + 0.03;
    vec3 neon = glowColor(mix(vec3(0.20, 0.70, 1.0), own / max(own.r, max(own.g, own.b)), 0.55));
    float seam = 0.5 - radius;
    if (age <= 0.0) // A shimmer runs ahead over the old picture.
        return color + neon * 0.35 * smoothstep(-0.12, 0.0, since) * exp(-seam * 45.0);
    float awake = smoothstep(0.0, 0.10, age) * (1.0 - smoothstep(0.62, 1.0, age));
    float rim = abs(radius - 0.5 * (age < 0.45 ? closing : opening));
    color += neon * awake * (1.1 * exp(-seam * 85.0) + 0.16 * exp(-seam * 13.0));
    color += (neon + 0.12) * awake * 0.9 * exp(-rim * 60.0);
    return color + neon * 0.35 * (1.0 - smoothstep(0.0, 0.06, since)) * exp(-seam * 45.0);
}
