#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float invColumns;
    float tileInset;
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

float coverage(vec2 local, float code) {
    if (code <= 0.0)
        return 0.0;
    float index = floor(code * 255.0 + 0.5);
    float lx = clamp(local.x, tileInset, 1.0 - tileInset);
    return texture(atlas, vec2((index + lx) * invColumns, local.y)).r;
}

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
    float ink = coverage(frac, data.a);

    vec3 bg = colorMode > 1.5 ? mix(background.rgb, data.rgb, 0.24) : background.rgb;
    if (glow > 0.0)
        bg += glow * vec3(0.02, 0.055, 0.08);

    vec3 color = bg;
    if (ink > 0.0) {
        vec3 fg = colorMode < 0.5 ? data.rgb : foreground.rgb;
        if (glow > 0.0)
            fg += glow * (vec3(0.28, 0.48, 0.6) + 0.3 * fg);
        // Blend light instead of display values (gamma 2 is close enough).
        // Thin antialiased strokes would otherwise lose most of their energy.
        color = sqrt(mix(bg * bg, fg * fg, ink));
    }

    if (scanlines > 0.5)
        color *= 0.95 + 0.05 * cos(pixelY * 1.5707963);
    fragColor = vec4(color, 1.0) * qt_Opacity;
}
