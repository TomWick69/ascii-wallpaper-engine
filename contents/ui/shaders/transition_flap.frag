#version 440
#extension GL_GOOGLE_include_directive : enable
#define COARSE_CELLS
#define LARGE_GLYPHS
#include "transition.glsl"

const float FLIPS = 4.0;

// What a flap shows after n flips: the old picture, random letters, and
// finally the new picture. "local" is the position on the flap, 0 to 1.
vec3 face(vec2 tile, vec2 local, float n, float scale) {
    vec2 grid = min((tile + local) * scale, gridSize - 0.001);
    if (n < 0.5)
        return before(grid);
    if (n > FLIPS - 0.5)
        return after(grid);
    vec3 text = fetchCell(tile, 0.0, steps).rgb;
    vec3 paper = fetchCell(tile, 1.0, steps).rgb;
    text *= text;
    paper *= paper;
    // Always light letters on a dark board.
    vec3 board = inverted > 0.5 ? 0.5 * text : vec3(0.012) + 0.30 * paper;
    vec3 letter = inverted > 0.5 ? paper : 1.1 * max(text, vec3(0.22));
    return mix(board, letter, glyph(local, anyGlyph(tile, n), scale));
}

// A departure board: every flap falls through a few letters before the new
// picture clicks into place. The clatter runs across the board diagonally.
vec3 transition(vec2 grid, float t) {
    float scale = exp2(steps);
    vec2 scaled = grid / scale;
    vec2 tile = floor(scaled);
    vec2 local = scaled - tile;
    vec2 place = (tile + 0.5) * scale / gridSize;

    float start = 0.02 + 0.44 * (0.72 * place.x + 0.28 * place.y) + 0.07 * hash12(tile + seed);
    float done = (t - start) / 0.105;
    if (done <= 0.0)
        return before(grid);
    if (done >= FLIPS)
        return after(grid);
    float n = floor(done);
    float phase = done - n;

    // Gravity: a flap starts slowly and slaps down.
    float angle = phase * phase * (1.6 - 0.6 * phase) * PI;
    float lean = cos(angle);
    float fromHinge = abs(local.y - 0.5) * 2.0;
    bool top = local.y < 0.5;
    vec2 at = local;
    float shade;
    if (fromHinge < (top ? lean : -lean)) {
        // The falling flap. Past the hinge it shows its back, the next picture.
        at.y = 0.5 - 0.5 * fromHinge / lean;
        shade = top ? 0.35 + 0.65 * lean : 0.45 - 0.55 * lean;
        n += top ? 0.0 : 1.0;
    } else if (top) {
        shade = mix(0.35, 1.0, smoothstep(0.0, 0.4 * PI, angle));
        n += 1.0;
    } else {
        // The flap throws its shadow on the half below.
        shade = 1.0 - smoothstep(0.15, 0.55, phase) * (0.65 - 0.325 * fromHinge);
    }

    // Hinge and gaps are visible while the board is moving.
    float busy = smoothstep(0.0, 0.5, done) * (1.0 - smoothstep(FLIPS - 0.35, FLIPS, done));
    float pixel = 1.0 / (cellPixels * scale);
    vec2 rim = min(local, 1.0 - local);
    float gap = 0.8 * step(0.5 * fromHinge, pixel) + 0.75 * step(rim.x, 3.0 * pixel) + 0.75 * step(rim.y, 1.5 * pixel);
    return face(tile, at, n, scale) * shade * (1.0 - busy * min(1.0, gap));
}
