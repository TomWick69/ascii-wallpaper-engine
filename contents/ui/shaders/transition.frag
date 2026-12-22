#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 foreground;
    vec4 background;
    vec2 resolution;
    vec2 gridSize;
    vec2 invGridSize;
    vec2 gridScale;
    float invColumns;
    float tileInset;
    float levels;
    float colorMode;
    float scanlines;
    float contrast;
    float brightness;
    float invGamma;
    float ditherMode;
    float ditherStrength;
    float progress;
    float elapsed;
    float maxPower;
    float seed;
    float transitionStyle; // 0 = Focus zoom (uniform, video style), 1 = Quadtree shatter (mixed)
};
layout(binding = 1) uniform sampler2D media;
layout(binding = 2) uniform sampler2D cells;
layout(binding = 3) uniform sampler2D atlas;
layout(binding = 4) uniform sampler2D ink;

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

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float valueNoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float coverageIndex(vec2 local, float index) {
    if (index <= 0.0)
        return 0.0;
    float lx = clamp(local.x, tileInset, 1.0 - tileInset);
    return texture(atlas, vec2((index + lx) * invColumns, local.y)).r;
}

vec3 sampleBox(vec2 cellMin, float scale) {
    vec2 halfTexel = 0.25 * invGridSize;
    vec2 maxUv = vec2(1.0) - halfTexel;
    // At <=2.2x scale, 4 bilinear taps cover the exact 4x4 sub-texel box (2.25x fewer reads).
    if (scale <= 2.2) {
        vec3 sum4 = (
            texture(media, clamp((cellMin + vec2(0.25, 0.25) * scale) * invGridSize, halfTexel, maxUv)).rgb +
            texture(media, clamp((cellMin + vec2(0.75, 0.25) * scale) * invGridSize, halfTexel, maxUv)).rgb +
            texture(media, clamp((cellMin + vec2(0.25, 0.75) * scale) * invGridSize, halfTexel, maxUv)).rgb +
            texture(media, clamp((cellMin + vec2(0.75, 0.75) * scale) * invGridSize, halfTexel, maxUv)).rgb
        );
        return adjust(toLinear(sum4 * 0.25));
    }
    vec3 sum = vec3(0.0);
    for (int iy = 0; iy < 3; ++iy) {
        float oy = (float(iy) + 0.5) * (1.0 / 3.0);
        for (int ix = 0; ix < 3; ++ix) {
            float ox = (float(ix) + 0.5) * (1.0 / 3.0);
            vec2 uv = clamp((cellMin + vec2(ox, oy) * scale) * invGridSize, halfTexel, maxUv);
            sum += texture(media, uv).rgb;
        }
    }
    return adjust(toLinear(sum * (1.0 / 9.0)));
}

float probeBoxLuma(vec2 cellMin, float scale) {
    vec2 halfTexel = 0.25 * invGridSize;
    vec2 maxUv = vec2(1.0) - halfTexel;
    vec3 probeRgb = (
        texture(media, clamp((cellMin + vec2(0.25, 0.25) * scale) * invGridSize, halfTexel, maxUv)).rgb +
        texture(media, clamp((cellMin + vec2(0.75, 0.25) * scale) * invGridSize, halfTexel, maxUv)).rgb +
        texture(media, clamp((cellMin + vec2(0.25, 0.75) * scale) * invGridSize, halfTexel, maxUv)).rgb +
        texture(media, clamp((cellMin + vec2(0.75, 0.75) * scale) * invGridSize, halfTexel, maxUv)).rgb
    ) * 0.25;
    vec3 adj = clamp((probeRgb - 0.5) * contrast + 0.5 + brightness, 0.0, 1.0);
    float l = dot(adj, luma);
    return abs(invGamma - 1.0) > 1e-4 ? pow(max(l, 0.0), invGamma) : l;
}

vec4 compositeCell(vec2 pixel, vec2 curFrac, vec3 rgb, float idx, float decodeAmt, float boxA, float glyphA) {
    float coverage = coverageIndex(curFrac, idx);
    vec3 bg = colorMode > 1.5 ? mix(background.rgb, rgb, 0.24) : background.rgb;
    vec3 fg = colorMode < 0.5 ? rgb : foreground.rgb;
    if (decodeAmt > 0.01) {
        vec3 gleam = mix(max(fg * 1.45 + 0.12, vec3(0.72)), vec3(0.96), 0.45);
        fg = mix(fg, gleam, 0.36 * decodeAmt);
    }

    // Same light-linear blend as glyphs.frag, so the last frame matches it.
    float ga = coverage * glyphA;
    float outA = ga + boxA * (1.0 - ga);
    vec3 outPremul = sqrt(mix(bg * bg, fg * fg, ga / max(outA, 1e-4))) * outA;
    if (scanlines > 0.5)
        outPremul *= 0.95 + 0.05 * cos(pixel.y * 1.5707963);
    return vec4(outPremul, outA) * qt_Opacity;
}

// Style 0: Video-accurate uniform scattered coarse-tile reveal -> smooth centered global resolution focus.
vec4 renderFocusZoom(vec2 pixel, vec2 grid, float u, vec2 seedVec) {
    // Fast path for final locked frames where all 1x cells read final cellData directly.
    if (u >= 0.985) {
        vec2 curTile = floor(grid);
        vec2 curFrac = grid - curTile;
        vec4 data = texture(cells, (curTile + 0.5) * invGridSize);
        return compositeCell(pixel, curFrac, data.rgb, floor(data.a * 255.0 + 0.5), 0.0, 1.0, 1.0);
    }

    float startScale = clamp(gridSize.y / 13.5, 2.0, 12.0);
    vec2 pivotCells = floor(gridSize * 0.5);
    vec2 pivotPx = pivotCells / gridScale;

    // Phase 1: Uniform giant tiles pop in scattered over the previous/normal backdrop.
    const float T_REVEAL = 0.36;
    const float T_ZOOM_START = 0.32;
    const float T_ZOOM_END = 0.93;
    const float FADE_W = 0.11;

    float reveal = 1.0;
    float popDecode = 0.0;
    // Skip root-tile luma probing (4 texture fetches + valueNoise) once Phase 1 has completed.
    if (u < T_ZOOM_START + 0.08) {
        vec2 rootGrid = (pixel - pivotPx) * (gridScale / startScale) + pivotCells;
        vec2 rootTile = floor(rootGrid);
        vec2 rootCellMin = (rootTile - pivotCells) * startScale + pivotCells;
        float rootLuma = probeBoxLuma(rootCellMin, startScale);

        float nCluster = valueNoise(rootTile * 0.28 + seedVec);
        float nRand = hash12(rootTile + seedVec + vec2(17.3, 41.7));
        float rootOrder = smoothstep(0.16, 0.84, 0.42 * nCluster + 0.46 * nRand + 0.12 * (1.0 - rootLuma));
        float tAppear = rootOrder * (T_REVEAL - FADE_W);
        reveal = max(smoothstep(tAppear, tAppear + FADE_W, u), smoothstep(T_ZOOM_START, T_REVEAL + 0.02, u));
        if (reveal <= 0.0001)
            return vec4(0.0);
        popDecode = 1.0 - smoothstep(0.0, 0.13, max(0.0, u - tAppear));
    }

    // Phase 2: Uniform global cell-size zoom down to 1x, centered on the grid-aligned pivot.
    float z = clamp((u - T_ZOOM_START) / (T_ZOOM_END - T_ZOOM_START), 0.0, 1.0);
    // Smooth ease-in-out with exponential scale interpolation for perceptually even tightening.
    float zSmooth = z * z * (3.0 - 2.0 * z);
    float zCurve = mix(z, zSmooth, 0.72);
    float curScale = (z >= 1.0) ? 1.0 : pow(startScale, 1.0 - zCurve);

    vec2 curGrid = (curScale <= 1.0001) ? grid : ((pixel - pivotPx) * (gridScale / curScale) + pivotCells);
    vec2 curTile = floor(curGrid);
    vec2 curFrac = curGrid - curTile;

    // Subtle terminal-decode shimmer right when giant tiles appear and gently during active focus.
    float focusMotion = sin(z * 3.14159265) * 0.22;
    float decodeAmt = max(popDecode * 0.75, focusMotion) * smoothstep(0.985, 0.92, u);

    vec3 rgb;
    float idx;

    // Final focus lock: stagger-lock 1x cells onto exact cellData (with Sobel edges) over [0.93, 0.98].
    bool useFinalCells = false;
    if (curScale <= 1.0001) {
        float lockT = 0.93 + 0.05 * hash12(curTile + seedVec + vec2(9.1, 3.7));
        useFinalCells = (u >= lockT) || (u >= 0.985);
    }

    if (useFinalCells) {
        vec4 data = texture(cells, (curTile + 0.5) * invGridSize);
        rgb = data.rgb;
        idx = floor(data.a * 255.0 + 0.5);
    } else {
        vec2 cellMin = (curTile - pivotCells) * curScale + pivotCells;
        rgb = sampleBox(cellMin, curScale);
        float dither = ditherMode > 0.5 ? bayerThreshold(curTile) * ditherStrength : 0.0;
        mapCell(rgb, dither, -1.0, rgb, idx);
    }

    if (decodeAmt > 0.01 && !useFinalCells) {
        float tick = floor(elapsed * 22.0 + hash12(curTile + seedVec) * 9.0);
        float jitter = hash12(curTile + vec2(tick * 1.37, floor(curScale * 4.0) + seed)) - 0.5;
        if (idx >= 0.5 && idx < levels) {
            float span = max(3.0, levels * 0.32) * decodeAmt;
            idx = clamp(floor(idx + jitter * span + 0.5), 1.0, levels - 1.0);
        } else if (curScale > 1.5 && decodeAmt > 0.35
                && hash12(curTile + vec2(tick * 2.13, seed)) > 0.80) {
            float spark = 1.0 + floor(hash12(curTile + vec2(tick, seed * 0.5)) * min(4.0, levels - 1.0));
            idx = clamp(spark, 1.0, levels - 1.0);
        }
    }

    float boxA = smoothstep(0.0, 0.85, reveal);
    float glyphA = smoothstep(0.10, 1.0, reveal);
    return compositeCell(pixel, curFrac, rgb, idx, decodeAmt, boxA, glyphA);
}

// Style 1: Staggered per-cell quadtree subdivision (4x/8x -> 2x -> 1x).
vec4 renderQuadtree(vec2 pixel, vec2 grid, float u, vec2 seedVec) {
    int maxLvl = int(clamp(floor(maxPower + 0.5), 1.0, 4.0));
    const float T_COVER = 0.40;
    const float FADE_W = 0.10;
    const float T_REFINE_START = 0.32;
    const float T_REFINE_END = 0.94;
    float stepSpan = (T_REFINE_END - T_REFINE_START) / float(maxLvl);
    float rootStageEnd = T_REFINE_START + stepSpan + (maxLvl > 1 ? 0.12 * stepSpan : 0.0);

    float tAppear = 0.0;
    float reveal = 1.0;
    // Skip root-tile 4-tap luma probe & noise once all root tiles are guaranteed revealed and split.
    if (u < max(T_COVER + 0.14, rootStageEnd)) {
        float rootScale = exp2(float(maxLvl));
        vec2 rootTile = floor(grid / rootScale);
        float rootLuma = probeBoxLuma(rootTile * rootScale, rootScale);

        float nCluster = valueNoise(rootTile * 0.28 + seedVec);
        float nRand = hash12(rootTile + seedVec + vec2(17.3, 41.7));
        float rootOrder = smoothstep(0.16, 0.84, 0.42 * nCluster + 0.46 * nRand + 0.12 * (1.0 - rootLuma));
        tAppear = rootOrder * (T_COVER - FADE_W);
        reveal = smoothstep(tAppear, tAppear + FADE_W, u);

        if (reveal <= 0.0001)
            return vec4(0.0);
    }

    int lvl = maxLvl;
    float splitAge = 1.0;

    for (int k = 4; k >= 1; --k) {
        if (k > maxLvl)
            continue;
        int s = maxLvl - k;
        float stageStart = T_REFINE_START + float(s) * stepSpan - (s > 0 ? 0.22 * stepSpan : 0.0);
        float stageEnd = T_REFINE_START + float(s + 1) * stepSpan + (s < maxLvl - 1 ? 0.12 * stepSpan : 0.0);

        if (u >= stageEnd + 0.095) {
            lvl = k - 1;
            splitAge = 1.0;
            continue;
        }

        float pScale = exp2(float(k));
        vec2 pTile = floor(grid / pScale);
        vec2 lvlOff = vec2(float(k) * 19.3, float(k) * 7.9);
        float pOrder = smoothstep(0.14, 0.86,
            0.44 * valueNoise(pTile * 0.26 + seedVec + lvlOff)
            + 0.56 * hash12(pTile + seedVec + lvlOff * 1.7));
        float splitT = mix(stageStart, stageEnd, pOrder);
        if (k == maxLvl)
            splitT = min(stageEnd, max(splitT, tAppear + FADE_W * 0.85));

        if (u >= splitT) {
            lvl = k - 1;
            splitAge = u - splitT;
        } else {
            break;
        }
    }

    float popDecode = (lvl == maxLvl) ? (1.0 - smoothstep(0.0, 0.14, max(0.0, u - tAppear))) : 0.0;
    float splitDecode = (lvl < maxLvl) ? (1.0 - smoothstep(0.0, 0.095, splitAge)) : 0.0;
    float decodeAmt = max(popDecode * 0.8, splitDecode) * smoothstep(0.99, 0.94, u);

    vec3 rgb;
    float idx;
    vec2 curTile;
    vec2 curFrac;

    if (lvl == 0) {
        curTile = floor(grid);
        curFrac = grid - curTile;
        vec4 data = texture(cells, (curTile + 0.5) * invGridSize);
        rgb = data.rgb;
        idx = floor(data.a * 255.0 + 0.5);
    } else {
        float curScale = exp2(float(lvl));
        vec2 scaled = grid / curScale;
        curTile = floor(scaled);
        curFrac = scaled - curTile;
        rgb = sampleBox(curTile * curScale, curScale);
        float dither = ditherMode > 0.5 ? bayerThreshold(curTile) * ditherStrength : 0.0;
        mapCell(rgb, dither, -1.0, rgb, idx);
    }

    if (decodeAmt > 0.01) {
        float tick = floor(elapsed * 22.0 + hash12(curTile + seedVec) * 9.0);
        float jitter = hash12(curTile + vec2(tick * 1.37, float(lvl) * 7.13 + seed)) - 0.5;
        if (idx >= 0.5 && idx < levels) {
            float span = max(4.0, levels * 0.42) * decodeAmt;
            idx = clamp(floor(idx + jitter * span + 0.5), 1.0, levels - 1.0);
        } else if (lvl > 0 && decodeAmt > 0.30
                && hash12(curTile + vec2(tick * 2.13, float(lvl) * 3.7 + seed)) > 0.78) {
            float spark = 1.0 + floor(hash12(curTile + vec2(tick, seed * 0.5)) * min(4.0, levels - 1.0));
            idx = clamp(spark, 1.0, levels - 1.0);
        }
    }

    float boxA = lvl < maxLvl ? 1.0 : smoothstep(0.0, 0.85, reveal);
    float glyphA = lvl < maxLvl ? 1.0 : smoothstep(0.12, 1.0, reveal);
    return compositeCell(pixel, curFrac, rgb, idx, decodeAmt, boxA, glyphA);
}

void main() {
    float u = clamp(progress, 0.0, 1.0);
    if (u <= 0.0001) {
        fragColor = vec4(0.0);
        return;
    }

    vec2 pixel = qt_TexCoord0 * resolution;
    vec2 grid = pixel * gridScale;
    vec2 seedVec = vec2(seed * 0.37 + 1.7, seed * 0.71 + 4.3);

    if (transitionStyle < 0.5)
        fragColor = renderFocusZoom(pixel, grid, u, seedVec);
    else
        fragColor = renderQuadtree(pixel, grid, u, seedVec);
}
