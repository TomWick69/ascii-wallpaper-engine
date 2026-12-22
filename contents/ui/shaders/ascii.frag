#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float levels;
    vec2 gridSize;
    vec2 cellUv;      // one cell in texture coordinates
    float lodBias;    // picks the mip level matching oversized cells
    float inverted;   // 1: dark ink on light paper
    float ditherMode;
    float ditherStrength;
    float edgeStrength;
    float contrast;
    float brightness;
    float invGamma;
    float colorMode;
    float tileFill;   // how strongly the picture tints the background
    vec4 foreground;
    vec4 background;
};
layout(binding = 1) uniform sampler2D media;
layout(binding = 2) uniform sampler2D ink;

const vec3 luma = vec3(0.2126, 0.7152, 0.0722);

vec3 toLinear(vec3 c) {
    return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

vec3 toDisplay(vec3 c) {
    return max(1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, vec3(0.0));
}

// Bayer's 2x2 seed, expanded least significant coordinate bits first.
// Floating point arithmetic also works on the GLSL ES 100 qsb target.
float bayerSeed(vec2 p) {
    vec2 b = mod(floor(p), 2.0);
    return 2.0 * abs(b.x - b.y) + b.y;
}

float bayerThreshold(vec2 cell) {
    float rank = 4.0 * bayerSeed(cell) + bayerSeed(cell * 0.5);
    if (ditherMode > 1.5)
        return (4.0 * rank + bayerSeed(cell * 0.25) + 0.5) * (1.0 / 64.0) - 0.5;
    return (rank + 0.5) * (1.0 / 16.0) - 0.5;
}

vec4 table(float x, float row) {
    return texture(ink, vec2((x + 0.5) / 256.0, (row + 0.5) / 5.0));
}

float unpack(vec4 fixedPoint) {
    return (fixedPoint.r * 65280.0 + fixedPoint.g * 255.0) / 65535.0;
}

vec3 light(vec2 uv) {
    return toLinear(texture(media, uv, lodBias).rgb);
}

vec3 adjust(vec3 linearRgb) {
    vec3 rgb = clamp((toDisplay(linearRgb) - 0.5) * contrast + 0.5 + brightness, 0.0, 1.0);
    return abs(invGamma - 1.0) > 1e-4 ? pow(rgb, vec3(invGamma)) : rgb;
}

// How much ink a spot deserves, 0 to 1. Even steps look evenly spaced.
float tone(vec3 linearRgb) {
    vec3 rgb = adjust(linearRgb);
    float l = sqrt(dot(rgb * rgb, luma));
    return inverted > 0.5 ? 1.0 - l : l;
}

// Tint the background towards a color. On light paper mix display values, where
// a little light goes a long way. It would otherwise wash out the dark tones.
vec3 tint(vec3 from, vec3 to, float amount) {
    if (inverted < 0.5)
        return mix(from, to, amount);
    vec3 shade = mix(sqrt(from), sqrt(to), amount);
    return shade * shade;
}

// Split a cell's color between its tile and its glyph, so that together they
// average to the picture. Works on light (gamma 2), not display values.
void paint(vec3 rgb, float index, out vec3 paper, out vec3 text) {
    vec3 empty = background.rgb * background.rgb;
    vec3 full = foreground.rgb * foreground.rgb;
    vec3 picture = rgb * rgb;
    float bright = dot(picture, luma);
    float amount = sqrt(bright);
    if (inverted > 0.5) {
        bright = 1.0 - bright;
        amount = 1.0 - amount;
    }

    float fill = tileFill * mix(0.92, 0.42, smoothstep(0.05, 0.8, amount));
    if (colorMode > 1.5) {
        paper = tint(empty, picture, 0.55 * fill);
        text = full;
        return;
    }

    float cover = index < levels ? unpack(table(levels - 1.0, 1.0)) * amount
                                 : unpack(table(index, 1.0));
    cover = clamp(cover, 0.02, 0.98);
    bool truecolor = colorMode < 0.5;
    vec3 target = truecolor ? picture : mix(empty, full, bright);
    vec3 darkest = truecolor ? vec3(0.0) : min(empty, full);
    vec3 brightest = truecolor ? vec3(1.0) : max(empty, full);
    paper = tint(empty, target, fill);
    // Thin glyphs cannot carry all of a strong color. Leave more to the tile.
    vec3 limit = tint(empty, target, 0.85 * tileFill);
    paper = max(paper, min((target - cover * brightest) / (1.0 - cover), limit));
    paper = min(paper, max((target - cover * darkest) / (1.0 - cover), limit));
    text = clamp((target - (1.0 - cover) * paper) / cover, darkest, brightest);
}

void main() {
    // Two rows per cell: the glyph's color and index, then the tile's color.
    // Neighboring rows share a cell, which also keeps the mip level steady.
    vec2 spot = floor(qt_TexCoord0 * vec2(gridSize.x, 2.0 * gridSize.y));
    vec2 cell = vec2(spot.x, floor(spot.y * 0.5));
    bool tileRow = spot.y - 2.0 * cell.y > 0.5;
    vec2 uv = (cell + 0.5) * cellUv;

    // 2x4 square sub-texels cover the 1:2 cell exactly. Average light, not
    // display values, so fine bright detail keeps its energy.
    vec2 x = vec2(0.25 * cellUv.x, 0.0);
    vec2 y1 = vec2(0.0, 0.125 * cellUv.y);
    vec2 y3 = 3.0 * y1;
    vec3 s0 = light(uv - x - y3), s1 = light(uv + x - y3);
    vec3 s2 = light(uv - x - y1), s3 = light(uv + x - y1);
    vec3 s4 = light(uv - x + y1), s5 = light(uv + x + y1);
    vec3 s6 = light(uv - x + y3), s7 = light(uv + x + y3);
    vec3 mean = (s0 + s1 + s2 + s3 + s4 + s5 + s6 + s7) * 0.125;

    vec4 a = vec4(tone(s0), tone(s1), tone(s2), tone(s3));
    vec4 b = vec4(tone(s4), tone(s5), tone(s6), tone(s7));
    float density = tone(mean);
    if (ditherMode > 0.5)
        density = max(0.0, density + bayerThreshold(cell) * ditherStrength * density / levels);

    float index = -1.0;
    if (edgeStrength > 0.0) {
        // Within-cell gradient of perceived brightness.
        vec2 g = vec2(a.y + a.w + b.y + b.w - a.x - a.z - b.x - b.z,
                      b.x + b.y + b.z + b.w - a.x - a.y - a.z - a.w) * 0.25;
        if (dot(g, g) * edgeStrength > 0.09) {
            // The stroke follows the tangent. Correct for 1:2 cell spacing.
            g.y *= 0.5;
            vec2 m = abs(g);
            index = levels + (g.x * g.y > 0.0 ? 0.0 : 1.0);
            if (m.x > 2.4142 * m.y) index = levels + 2.0;
            if (m.y > 2.4142 * m.x) index = levels + 3.0;
        }
    }

    // The tile's color does not depend on which glyph of the ramp it is.
    if (index < 0.0 && tileRow)
        index = 0.0;
    if (index < 0.0) {
        // Among the glyphs with about the right amount of ink, take the one
        // whose strokes sit where the picture is bright within this cell.
        float peak = unpack(table(levels - 1.0, 1.0));
        float middle = floor(unpack(table(floor(sqrt(density) * 255.0 + 0.5), 0.0)) * (levels - 1.0) + 0.5);
        float reach = levels > 20.0 ? 10.0 : 1.0;
        vec4 wantA = peak * max(vec4(0.0), density + 1.5 * (a - density));
        vec4 wantB = peak * max(vec4(0.0), density + 1.5 * (b - density));
        // Flat areas have no shape to follow: walk along the plain ramp there.
        vec4 fa = a - density;
        vec4 fb = b - density;
        float flatness = 1.0 - smoothstep(0.004, 0.05, dot(fa, fa) + dot(fb, fb));
        float best = 1e9;
        index = middle;
        for (int i = 0; i <= 20; ++i) {
            float offset = float(i) - reach;
            float candidate = middle + offset;
            if (offset > reach || candidate > levels - 1.0)
                break;
            if (candidate < 0.0)
                continue;
            vec3 r0 = table(candidate, 2.0).rgb;
            vec3 r1 = table(candidate, 3.0).rgb;
            vec3 r2 = table(candidate, 4.0).rgb;
            vec4 da = vec4(r0, r1.r) - wantA;
            vec4 db = vec4(r1.gb, r2.rg) - wantB;
            float drift = dot(da + db, vec4(0.125));
            float cost = dot(da, da) + dot(db, db) + 24.0 * drift * drift
                         + flatness * (0.2 * abs(offset) + 4.0 * (1.0 - r2.b));
            if (cost < best) {
                best = cost;
                index = candidate;
            }
        }
    }

    vec3 paper;
    vec3 text;
    paint(adjust(mean), index, paper, text);
    // This intermediate RGBA8 target stores data. Blending is disabled.
    fragColor = tileRow ? vec4(sqrt(paper), 1.0) : vec4(sqrt(text), index * (1.0 / 255.0));
}
