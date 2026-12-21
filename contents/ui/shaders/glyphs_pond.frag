#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float invColumns;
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
    float pondAmount;
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D cells;
layout(binding = 2) uniform sampler2D atlas;
layout(binding = 3) uniform sampler2D offsets;

float coverage(vec2 local, float code) {
    if (code <= 0.0)
        return 0.0;
    float index = floor(code * 255.0 + 0.5);
    float lx = clamp(local.x, 0.5 / 16.0, 1.0 - 0.5 / 16.0);
    return texture(atlas, vec2((index + lx) * invColumns, local.y)).r;
}

void main() {
    vec2 pixel = qt_TexCoord0 * resolution;
    vec2 p = pixel;
    float glow = 0.0;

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

    vec2 grid = p * gridScale;
    vec2 tile = floor(grid);
    vec2 frac = grid - tile;
    vec2 uv = (tile + 0.5) * invGridSize;
    vec4 homeData = texture(cells, uv);
    vec4 data = homeData;
    float glint = 0.0;
    float ink = 0.0;

    if (pondAmount > 0.0 && all(greaterThanEqual(p, pondBounds.xy))
            && all(lessThan(p, pondBounds.zw))) {
        // Each glyph keeps its original shape, index and color. offInfo.zw holds
        // the exact maximum |displacement| in the 3x3 neighborhood so pixels that
        // cannot be reached by any neighbor skip the gather loop entirely.
        vec4 offInfo = texture(offsets, uv);
        vec2 maxShift = offInfo.zw * pondAmount;
        if (offInfo.z + offInfo.w <= 0.0) {
            ink = coverage(frac, homeData.a);
        } else if (frac.x >= maxShift.x && (1.0 - frac.x) > maxShift.x
                && frac.y >= maxShift.y && (1.0 - frac.y) > maxShift.y) {
            vec2 shift = offInfo.xy * pondAmount;
            vec2 local = frac - shift;
            if (all(greaterThanEqual(local, vec2(0.0))) && all(lessThan(local, vec2(1.0)))
                    && all(greaterThanEqual(tile, vec2(0.0))) && all(lessThan(tile, gridSize))) {
                ink = coverage(local, homeData.a);
                if (ink > 0.0)
                    glint = dot(shift, vec2(-0.45, -0.65));
            }
        } else {
            // Check the home cell first using already-fetched homeData & offInfo.xy
            // to skip 2 redundant texture reads and early-out immediately on opaque ink.
            vec2 homeShift = offInfo.xy * pondAmount;
            vec2 homeLocal = frac - homeShift;
            if (all(greaterThanEqual(homeLocal, vec2(0.0))) && all(lessThan(homeLocal, vec2(1.0)))
                    && all(greaterThanEqual(tile, vec2(0.0))) && all(lessThan(tile, gridSize))) {
                float alpha = coverage(homeLocal, homeData.a);
                if (alpha > 0.0) {
                    ink = alpha;
                    glint = dot(homeShift, vec2(-0.45, -0.65));
                }
            }
            if (ink < 1.0) {
                for (int y = -1; y <= 1; ++y) {
                    if ((y < 0 && frac.y >= maxShift.y) || (y > 0 && (1.0 - frac.y) > maxShift.y))
                        continue;
                    float homeY = tile.y + float(y);
                    if (homeY < 0.0 || homeY >= gridSize.y)
                        continue;
                    float centerY = (homeY + 0.5) * invGridSize.y;
                    for (int x = -1; x <= 1; ++x) {
                        if (x == 0 && y == 0)
                            continue;
                        if ((x < 0 && frac.x >= maxShift.x) || (x > 0 && (1.0 - frac.x) > maxShift.x))
                            continue;
                        float homeX = tile.x + float(x);
                        if (homeX < 0.0 || homeX >= gridSize.x)
                            continue;
                        vec2 center = vec2((homeX + 0.5) * invGridSize.x, centerY);
                        vec2 shift = texture(offsets, center).xy * pondAmount;
                        vec2 local = frac - vec2(float(x), float(y)) - shift;
                        if (all(greaterThanEqual(local, vec2(0.0))) && all(lessThan(local, vec2(1.0)))) {
                            vec4 glyph = texture(cells, center);
                            float alpha = coverage(local, glyph.a);
                            if (alpha > ink) {
                                ink = alpha;
                                data = glyph;
                                glint = dot(shift, vec2(-0.45, -0.65));
                                if (ink >= 1.0)
                                    break;
                            }
                        }
                    }
                    if (ink >= 1.0)
                        break;
                }
            }
        }
    } else {
        ink = coverage(frac, homeData.a);
    }

    vec3 bg = colorMode > 1.5 ? mix(background.rgb, homeData.rgb, 0.24) : background.rgb;
    if (glow > 0.0)
        bg += glow * vec3(0.02, 0.055, 0.08);

    vec3 color = bg;
    if (ink > 0.0) {
        vec3 fg = colorMode < 0.5 ? data.rgb : foreground.rgb;
        if (glow > 0.0)
            fg += glow * (vec3(0.28, 0.48, 0.6) + 0.3 * fg);
        color = mix(bg, fg, ink);
        if (glint != 0.0)
            color += ink * (0.26 * glint * fg + 0.32 * abs(glint) * (1.0 - fg));
    }

    if (scanlines > 0.5)
        color *= 0.95 + 0.05 * cos(pixel.y * 1.5707963);
    fragColor = vec4(color, 1.0) * qt_Opacity;
}
