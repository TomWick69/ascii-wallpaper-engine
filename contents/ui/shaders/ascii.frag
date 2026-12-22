#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float levels;
    float ditherMode;
    float ditherStrength;
    float edgeStrength;
    float contrast;
    float brightness;
    float invGamma;
    float colorMode;
    vec4 foreground;
    vec4 background;
    vec2 gridSize;
    vec2 invGridSize;
};
layout(binding = 1) uniform sampler2D media;
layout(binding = 2) uniform sampler2D ink;

// BEGIN SHARED: identical in ascii.frag and transition.frag, see tools/verify.py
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

float table(float x, float y) {
    vec2 fixedPoint = texture(ink, vec2(x, y)).rg;
    return (fixedPoint.r * 65280.0 + fixedPoint.g * 255.0) / 65535.0;
}

float inkOf(float index) {
    return table((index + 0.5) / 256.0, 0.75);
}

vec3 adjust(vec3 linearRgb) {
    vec3 rgb = clamp((toDisplay(linearRgb) - 0.5) * contrast + 0.5 + brightness, 0.0, 1.0);
    return abs(invGamma - 1.0) > 1e-4 ? pow(rgb, vec3(invGamma)) : rgb;
}

// Text can only emit as much light as its densest glyph has ink. Follow the
// picture closely in shadows and midtones and compress the highlights to fit.
// A ramp ending in a full block has nothing to compress.
float expose(float x, float peak) {
    float k = 2.4 * (1.0 - peak);
    return k < 0.01 ? x * peak : peak * (1.0 - exp(-k * x)) / (1.0 - exp(-k));
}

// Choose a glyph and its color so that ink * color + (1 - ink) * background
// averages to the light of the source cell. A stroke >= 0 forces an edge glyph.
void mapCell(vec3 rgb, float dither, float stroke, out vec3 color, out float index) {
    float peak = inkOf(levels - 1.0);
    vec3 target = toLinear(rgb);
    vec3 paper = toLinear(background.rgb);

    if (colorMode > 0.5) {
        // Fixed ink: density is the only variable. Dark ink on light paper
        // needs density where the picture is dark.
        float light = dot(target, luma);
        float density = dot(toLinear(foreground.rgb), luma) < dot(paper, luma)
                        ? 1.0 - sqrt(light) : expose(light, peak) / peak;
        float level = table((sqrt(density) * 255.0 + 0.5) / 256.0, 0.25);
        color = rgb;
        index = stroke < 0.0 ? clamp(floor(level * (levels - 1.0) + dither + 0.5), 0.0, levels - 1.0)
                             : levels + stroke;
        return;
    }

    // "need" is the ink required if the glyph used the purest possible color.
    vec3 delta = target - paper;
    vec3 room = mix(max(paper, 1e-4), max(1.0 - paper, 1e-4), step(0.0, delta));
    vec3 ratio = abs(delta) / room;
    float need = clamp(max(ratio.r, max(ratio.g, ratio.b)), 0.0, 1.0);
    float wanted = expose(need, peak);
    color = background.rgb;
    index = 0.0;
    if (wanted < 0.0008)
        return;
    // Share the brightness between density and color, then let the color
    // absorb the rounding to a real glyph.
    float level = table((pow(wanted / peak, 0.2) * 255.0 + 0.5) / 256.0, 0.25);
    index = stroke < 0.0 ? clamp(floor(level * (levels - 1.0) + dither + 0.5), 1.0, levels - 1.0)
                         : levels + stroke;
    float strength = min(1.0, wanted / max(inkOf(index), 1e-3));
    color = clamp(toDisplay(paper + delta / need * strength), 0.0, 1.0);
}
// END SHARED

vec3 light(vec2 uv) {
    return toLinear(texture(media, uv).rgb);
}

void main() {
    vec2 cell = floor(qt_TexCoord0 * gridSize);
    vec2 uv = (cell + 0.5) * invGridSize;

    // 2x4 square sub-texels cover the 1:2 cell exactly. Average light, not
    // display values, so fine bright detail keeps its energy.
    vec2 x = vec2(0.25 * invGridSize.x, 0.0);
    vec2 y1 = vec2(0.0, 0.125 * invGridSize.y);
    vec2 y3 = 3.0 * y1;
    vec3 tl = light(uv - x - y3) + light(uv - x - y1);
    vec3 tr = light(uv + x - y3) + light(uv + x - y1);
    vec3 bl = light(uv - x + y1) + light(uv - x + y3);
    vec3 br = light(uv + x + y1) + light(uv + x + y3);
    vec3 rgb = adjust((tl + tr + bl + br) * 0.125);

    float stroke = -1.0;
    if (edgeStrength > 0.0) {
        // Within-cell gradient of perceived brightness.
        vec4 q = sqrt(0.5 * vec4(dot(tl, luma), dot(tr, luma), dot(bl, luma), dot(br, luma)));
        vec2 g = vec2(q.y + q.w - q.x - q.z, q.z + q.w - q.x - q.y) * 0.5;
        if (dot(g, g) * edgeStrength > 0.3025) {
            // The stroke follows the tangent. Correct for 1:2 cell spacing.
            g.y *= 0.5;
            vec2 a = abs(g);
            stroke = g.x * g.y > 0.0 ? 0.0 : 1.0;
            if (a.x > 2.4142 * a.y) stroke = 2.0;
            if (a.y > 2.4142 * a.x) stroke = 3.0;
        }
    }

    vec3 color;
    float index;
    mapCell(rgb, ditherMode > 0.5 ? bayerThreshold(cell) * ditherStrength : 0.0, stroke, color, index);

    // This intermediate RGBA8 target stores data. Blending is disabled.
    fragColor = vec4(color, index * (1.0 / 255.0));
}
