#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float invColumns;
    float tileInset;
    float levels;
    float tileFill;
    float inverted;
    float colorMode;
    float scanlines;
    vec4 foreground;
    vec4 background;
    vec2 resolution;
    vec2 gridScale;
    vec2 gridSize;
    vec2 invGridSize;
    vec2 uMousePos;
    vec2 uMouseVel;
    vec2 uClickPos;
    float mouseMaxR2;
    float pushRadius;
    float pushStrength;
    float glowRadius;
    float glowStrength;
    float rippleCenter;
    float rippleScale;
    vec2 rippleBounds2;
};
layout(binding = 1) uniform sampler2D cells;
layout(binding = 2) uniform sampler2D atlas;
layout(binding = 3) uniform sampler2D ink;

float coverage(vec2 local, float code) {
    if (code <= 0.0)
        return 0.0;
    float index = floor(code * 255.0 + 0.5);
    float lx = clamp(local.x, tileInset, 1.0 - tileInset);
    return texture(atlas, vec2((index + lx) * invColumns, local.y)).r;
}

// BEGIN SHARED: identical in glyphs, glyphs_pond and transition.frag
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
void paint(vec4 data, out vec3 paper, out vec3 text) {
    vec3 empty = background.rgb * background.rgb;
    vec3 full = foreground.rgb * foreground.rgb;
    vec3 picture = data.rgb * data.rgb;
    float light = dot(picture, vec3(0.2126, 0.7152, 0.0722));
    float tone = sqrt(light);
    if (inverted > 0.5) {
        light = 1.0 - light;
        tone = 1.0 - tone;
    }

    float fill = tileFill * mix(0.92, 0.42, smoothstep(0.05, 0.8, tone));
    if (colorMode > 1.5) {
        paper = tint(empty, picture, 0.55 * fill);
        text = full;
        return;
    }

    // The table holds the ink of the ramp's densest glyph, or of this stroke.
    float index = floor(data.a * 255.0 + 0.5);
    float cover = texture(ink, vec2((index + 0.5) / 256.0, 1.5 / 5.0)).b;
    cover = clamp(index < levels ? cover * tone : cover, 0.02, 0.98);

    bool truecolor = colorMode < 0.5;
    vec3 target = truecolor ? picture : mix(empty, full, light);
    vec3 darkest = truecolor ? vec3(0.0) : min(empty, full);
    vec3 brightest = truecolor ? vec3(1.0) : max(empty, full);
    paper = tint(empty, target, fill);
    // Thin glyphs cannot carry all of a strong color. Leave more to the tile.
    vec3 limit = tint(empty, target, 0.85 * tileFill);
    paper = max(paper, min((target - cover * brightest) / (1.0 - cover), limit));
    paper = min(paper, max((target - cover * darkest) / (1.0 - cover), limit));
    text = clamp((target - (1.0 - cover) * paper) / cover, darkest, brightest);
}
// END SHARED

void main() {
    vec2 grid;
    float glow = 0.0;
    float pixelY = 0.0;

    if (mouseMaxR2 > 0.0 || rippleScale > 0.0) {
        vec2 pixel = qt_TexCoord0 * resolution;
        pixelY = pixel.y;
        vec2 p = pixel;

        if (mouseMaxR2 > 0.0) {
            vec2 delta = pixel - uMousePos;
            float dist2 = dot(delta, delta);
            if (dist2 < mouseMaxR2) {
                float dist = sqrt(dist2);
                if (pushStrength > 0.0 && dist < pushRadius) {
                    float falloff = 1.0 - smoothstep(0.0, pushRadius, dist);
                    p -= pushStrength * falloff * (0.48 * delta + 0.018 * uMouseVel);
                }
                if (glowStrength > 0.0 && dist < glowRadius) {
                    glow = glowStrength * (1.0 - smoothstep(0.0, glowRadius, dist));
                }
            }
        }

        if (rippleScale > 0.0) {
            vec2 delta = pixel - uClickPos;
            float dist2 = dot(delta, delta);
            if (dist2 >= rippleBounds2.x && dist2 < rippleBounds2.y) {
                float dist = sqrt(dist2);
                float wave = (dist - rippleCenter) * (1.0 / 24.0);
                float envelope = 1.0 - smoothstep(0.0, 3.0, abs(wave));
                p -= delta * (sin(wave * 3.0) * envelope * rippleScale / max(1.0, dist));
            }
        }

        grid = p * gridScale;
    } else {
        grid = qt_TexCoord0 * gridSize;
        if (scanlines > 0.5)
            pixelY = qt_TexCoord0.y * resolution.y;
    }

    vec2 tile = floor(grid);
    vec2 frac = grid - tile;
    vec4 data = texture(cells, (tile + 0.5) * invGridSize);
    float strokes = coverage(frac, data.a);

    vec3 paper;
    vec3 text;
    paint(data, paper, text);
    if (glow > 0.0) {
        paper += glow * (vec3(0.002, 0.008, 0.015) + 0.25 * paper);
        text += glow * (vec3(0.08, 0.2, 0.3) + 0.5 * text);
    }
    vec3 color = sqrt(min(mix(paper, text, strokes), 1.0));

    if (scanlines > 0.5)
        color *= 0.95 + 0.05 * cos(pixelY * 1.5707963);
    fragColor = vec4(color, 1.0) * qt_Opacity;
}
