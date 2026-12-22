#version 440
#extension GL_GOOGLE_include_directive : enable
#define COARSE_CELLS
#define LARGE_GLYPHS
#include "transition.glsl"

// Large characters appear and shatter into quarters, each at its own time.
// Runs backwards for ASCII to normal.
vec3 transition(vec2 grid, float t) {
    float u = outgoing > 0.5 ? 1.0 - t : t;
    float power = steps;
    float scale = exp2(steps);
    vec2 tile = floor(grid / scale);
    float born = 0.13 * (valueNoise(tile * 0.28 + seed) + hash12(tile + seed));
    float shown = smoothstep(born, born + 0.08, u);
    if (shown <= 0.0)
        return plainPicture(grid);

    bool splitting = true;
    for (int i = 0; i < 4; ++i) {
        if (splitting && power > 0.5) {
            float when = 0.32 + (float(i) + 0.85 * hash12(tile + seed + power * 5.7)) * 0.558 / steps;
            when = max(when, born + 0.06);
            splitting = u >= when;
            if (splitting) {
                born = when;
                power -= 1.0;
                scale *= 0.5;
                tile = floor(grid / scale);
            }
        }
    }
    float age = u - born;
    float scramble = u > 0.97 ? 0.0 : 1.0 - smoothstep(0.02, 0.09, age);
    vec3 light = drawCell(grid / scale - tile, tile, fetchCell(tile, 0.0, power), fetchCell(tile, 1.0, power).rgb,
                          scramble, 1.0 - smoothstep(0.0, 0.07, age), scale);
    return shown < 1.0 ? mix(plainPicture(grid), light, shown) : light;
}
