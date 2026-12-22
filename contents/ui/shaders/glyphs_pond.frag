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
    float pondAmount;
    float pondLight;
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D cells;
layout(binding = 2) uniform sampler2D atlas;
layout(binding = 3) uniform sampler2D offsets;
layout(binding = 4) uniform sampler2D water;

float coverage(vec2 local, float code) {
    if (code <= 0.0)
        return 0.0;
    float index = floor(code * 255.0 + 0.5);
    float lx = clamp(local.x, tileInset, 1.0 - tileInset);
    return texture(atlas, vec2((index + lx) * invColumns, local.y)).r;
}

// Glyphs drifting apart by less than a pixel would leave hairline cracks.
// Extending each one by half a device pixel closes them.
bool covers(vec2 local) {
    vec2 rim = vec2(tileInset, 0.5 * tileInset);
    return all(greaterThanEqual(local, -rim)) && all(lessThan(local, 1.0 + rim));
}

// Draw the glyph living in a neighboring cell if it drifted over this pixel.
void visit(vec2 neighbor, vec2 tile, vec2 frac, inout float ink, inout vec4 data) {
    vec2 home = tile + neighbor;
    if (ink >= 1.0 || any(lessThan(home, vec2(0.0))) || any(greaterThanEqual(home, gridSize)))
        return;
    vec2 center = (home + 0.5) * invGridSize;
    vec2 local = frac - neighbor - texture(offsets, center).xy * pondAmount;
    if (!covers(local))
        return;
    vec4 glyph = texture(cells, center);
    float alpha = coverage(local, glyph.a);
    if (alpha > ink) {
        ink = alpha;
        data = glyph;
    }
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
    float lit = 0.0;
    float ink = 0.0;

    // Each glyph keeps its original shape, index and color. offInfo.xy is this
    // cell's displacement, zw the largest one in its 3x3 neighborhood. Where
    // that is zero the water is still and the plain path below is exact.
    vec4 offInfo = vec4(0.0);
    if (pondAmount > 0.0 && all(greaterThanEqual(p, pondBounds.xy)) && all(lessThan(p, pondBounds.zw)))
        offInfo = texture(offsets, uv);

    if (offInfo.z + offInfo.w <= 0.0) {
        ink = coverage(frac, homeData.a);
    } else {
        // Light falls from the upper left: slopes facing it brighten, the far
        // side of every ripple darkens. The slope is trimmed as in reach.frag,
        // so the light eases out exactly where the water counts as calm.
        vec2 slope = texture(water, p / resolution).ba;
        float steep = length(slope);
        lit = dot(slope, vec2(0.6, 0.8)) * pondLight
              * max(0.0, steep - 0.06) / (max(steep, 0.06) * sqrt(1.0 + steep * steep));

        vec2 local = frac - offInfo.xy * pondAmount;
        if (covers(local) && all(greaterThanEqual(tile, vec2(0.0))) && all(lessThan(tile, gridSize)))
            ink = coverage(local, homeData.a);

        // Only glyphs across a border within reach can cover this pixel.
        // Usually that is at most the nearest border on each axis.
        vec2 reach = offInfo.zw * pondAmount + vec2(tileInset, 0.5 * tileInset);
        vec2 side = vec2(frac.x < 0.5 ? -1.0 : 1.0, frac.y < 0.5 ? -1.0 : 1.0);
        vec2 border = min(frac, 1.0 - frac);
        bool nearX = border.x <= reach.x;
        bool nearY = border.y <= reach.y;
        if (nearX)
            visit(vec2(side.x, 0.0), tile, frac, ink, data);
        if (nearY)
            visit(vec2(0.0, side.y), tile, frac, ink, data);
        if (nearX && nearY)
            visit(side, tile, frac, ink, data);

        // Right behind the pointer glyphs can travel in from the far side too.
        bool farX = 1.0 - border.x <= reach.x;
        bool farY = 1.0 - border.y <= reach.y;
        if (farX) {
            visit(vec2(-side.x, 0.0), tile, frac, ink, data);
            if (nearY)
                visit(vec2(-side.x, side.y), tile, frac, ink, data);
        }
        if (farY) {
            visit(vec2(0.0, -side.y), tile, frac, ink, data);
            if (nearX)
                visit(vec2(side.x, -side.y), tile, frac, ink, data);
            if (farX)
                visit(-side, tile, frac, ink, data);
        }
    }

    vec3 bg = colorMode > 1.5 ? mix(background.rgb, homeData.rgb, 0.24) : background.rgb;
    if (glow > 0.0)
        bg += glow * vec3(0.02, 0.055, 0.08);

    vec3 fg = colorMode < 0.5 ? data.rgb : foreground.rgb;
    if (glow > 0.0)
        fg += glow * (vec3(0.28, 0.48, 0.6) + 0.3 * fg);

    // Blend light instead of display values (gamma 2 is close enough).
    // Thin antialiased strokes would otherwise lose most of their energy.
    vec3 paper = bg * bg;
    vec3 text = fg * fg;
    if (lit != 0.0) {
        // Crests catch a highlight in the picture's own color, and enough of
        // it spills between the letters to show the ring over empty areas.
        float crest = max(lit, 0.0);
        text = text * (lit > 0.0 ? 1.0 + 1.5 * lit : 1.0 / (1.0 - 1.6 * lit)) + 0.22 * crest * crest;
        paper += (0.03 + 0.2 * (colorMode < 0.5 ? homeData.rgb * homeData.rgb : text)) * crest;
    }
    vec3 color = sqrt(min(mix(paper, text, ink), 1.0));

    if (scanlines > 0.5)
        color *= 0.95 + 0.05 * cos(pixel.y * 1.5707963);
    fragColor = vec4(color, 1.0) * qt_Opacity;
}
