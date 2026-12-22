#version 440
#extension GL_GOOGLE_include_directive : enable
#define COARSE_CELLS
#define LARGE_GLYPHS
#include "transition.glsl"

// Oversized characters sweep in from the right, then every step halves them.
// Finer cells grow over the coarser ones, brightest first, scramble briefly
// and settle before the next step starts. Runs backwards for ASCII to normal.
vec3 transition(vec2 grid, float t) {
    float u = outgoing > 0.5 ? 1.0 - t : t;
    vec3 light = vec3(0.0);
    float open = 1.0; // what the finer cells left uncovered
    float stage = 1.0 / (steps + 1.0);

    // Finest first, so everything hidden below is never drawn.
    for (int i = 0; i <= 4; ++i) {
        float power = float(i);
        float age = u / stage - (steps - power);
        if (age > 0.0 && power <= steps && open > 0.005) {
            float scale = exp2(power);
            vec2 scaled = grid / scale;
            vec2 tile = floor(scaled);
            vec4 data = fetchCell(tile, 0.0, power);
            vec3 paper = fetchCell(tile, 1.0, power).rgb;
            float shown = 1.0;
            float scramble = 0.0;
            float fresh = 0.0;
            if (age < 1.0) {
                vec2 place = (tile + 0.5) / ceil(gridSize / scale);
                float bright = dot(mix(paper, data.rgb, 0.4), vec3(0.299, 0.587, 0.114));
                float order = 0.58 * (1.0 - place.x)
                              + 0.26 * valueNoise(place * vec2(9.0, 5.0) + seed)
                              + 0.16 * hash12(tile + seed + power * 11.0)
                              - 0.30 * smoothstep(0.45, 0.9, bright);
                float since = age - 0.46 * clamp(order, 0.0, 1.0);
                float settle = 0.10 + 0.30 * hash12(tile + seed * 1.3 + power);
                shown = smoothstep(0.0, 0.09, since);
                scramble = 1.0 - smoothstep(settle, settle + 0.14, since);
                fresh = 1.0 - smoothstep(0.0, 0.22, since);
            }
            if (shown > 0.0) {
                light += open * shown * drawCell(scaled - tile, tile, data, paper, scramble, fresh, scale);
                open *= 1.0 - shown;
            }
        }
    }
    return open < 0.005 ? light : light + open * plainPicture(grid);
}
