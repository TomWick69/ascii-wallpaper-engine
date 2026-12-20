#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float columns;
    float colorMode;
    float scanlines;
    vec4 foreground;
    vec4 background;
    vec2 resolution;
    vec2 gridSize;
    vec2 uMousePos;
    vec2 uMouseVel;
    vec2 uClickPos;
    float uClickTime;
    float pushRadius;
    float pushStrength;
    float glowRadius;
    float glowStrength;
    float rippleRadius;
    float rippleStrength;
    float pondStrength;
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D cells;
layout(binding = 2) uniform sampler2D atlas;
layout(binding = 3) uniform sampler2D offsets;

float coverage(vec2 local, float code) {
    float index = floor(code * 255.0 + 0.5);
    local.x = clamp(local.x, 0.5 / 16.0, 1.0 - 0.5 / 16.0);
    return texture(atlas, vec2((index + local.x) / columns, local.y)).r;
}

void main() {
    vec2 pixel = qt_TexCoord0 * resolution;
    vec2 p = pixel;
    float glow = 0.0;
    if (pushStrength + glowStrength > 0.0) {
        vec2 delta = pixel - uMousePos;
        float dist = length(delta);
        float falloff = 1.0 - smoothstep(0.0, pushRadius, dist);
        p -= pushStrength * falloff * (0.48 * delta + 0.018 * uMouseVel);
        glow = glowStrength * (1.0 - smoothstep(0.0, glowRadius, dist));
    }
    if (rippleStrength > 0.0 && uClickTime < 1.0) {
        vec2 delta = pixel - uClickPos;
        float dist = length(delta);
        float wave = (dist - uClickTime * rippleRadius) / 24.0;
        float envelope = 1.0 - smoothstep(0.0, 3.0, abs(wave));
        p -= delta / max(1.0, dist) * sin(wave * 3.0) * envelope
              * 16.0 * rippleStrength * (1.0 - uClickTime);
    }

    vec2 grid = p * gridSize / resolution;
    vec2 tile = floor(grid);
    vec2 uv = (tile + 0.5) / gridSize;
    vec4 data = texture(cells, uv);
    vec3 paper = data.rgb;
    float glint = 0.0;
    float ink = 0.0;
    if (pondStrength > 0.0 && all(greaterThanEqual(p, pondBounds.xy))
            && all(lessThan(p, pondBounds.zw))) {
        // Each glyph keeps its original shape, index and color. A displaced
        // neighbor can cross a tile boundary, so gather the closest 3x3 cells.
        float amount = sqrt(pondStrength);
        for (int y = -1; y <= 1; ++y) {
            for (int x = -1; x <= 1; ++x) {
                vec2 home = tile + vec2(float(x), float(y));
                vec2 center = (home + 0.5) / gridSize;
                vec2 shift = texture(offsets, center).xy * amount;
                vec2 local = grid - home - shift;
                if (all(greaterThanEqual(local, vec2(0.0))) && all(lessThan(local, vec2(1.0)))
                        && all(greaterThanEqual(home, vec2(0.0))) && all(lessThan(home, gridSize))) {
                    vec4 glyph = texture(cells, center);
                    float alpha = coverage(local, glyph.a);
                    if (alpha > ink) {
                        ink = alpha;
                        data = glyph;
                        glint = dot(shift, vec2(-0.45, -0.65));
                    }
                }
            }
        }
    } else {
        ink = coverage(fract(grid), data.a);
    }
    vec3 fg = colorMode < 0.5 ? data.rgb : foreground.rgb;
    vec3 bg = colorMode > 1.5 ? mix(background.rgb, paper, 0.24) : background.rgb;
    fg += glow * (vec3(0.28, 0.48, 0.6) + 0.3 * fg);
    bg += glow * vec3(0.02, 0.055, 0.08);
    vec3 color = mix(bg, fg, ink);
    color += ink * (0.26 * glint * fg + 0.32 * abs(glint) * (1.0 - fg));
    if (scanlines > 0.5)
        color *= 0.95 + 0.05 * cos(pixel.y * 1.5707963);
    fragColor = vec4(color, 1.0) * qt_Opacity;
}
