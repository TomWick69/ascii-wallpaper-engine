#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 resolution;
    vec2 gridSize;
    float invColumns;
    float tileInset;
    float levels;
    float inverted;
    float scanlines;
    float progress;
    float elapsed;
    float steps;      // how many times the grid doubles, 1 to 4
    float seed;
    float transitionStyle; // 0: resolution build-up, 1: quadtree shatter
};
// The same picture on ever coarser grids: cells holds the final one, cells1
// has characters twice as large, cells2 four times, and so on.
layout(binding = 1) uniform sampler2D cells;
layout(binding = 2) uniform sampler2D cells1;
layout(binding = 3) uniform sampler2D cells2;
layout(binding = 4) uniform sampler2D cells3;
layout(binding = 5) uniform sampler2D cells4;
layout(binding = 6) uniform sampler2D atlas;      // scaled to the final cells
layout(binding = 7) uniform sampler2D atlasLarge; // full size, mipmapped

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

// Two rows per cell: 0 holds the glyph's color and index, 1 the tile's color.
vec4 fetchCell(vec2 tile, float row, float power) {
    vec2 uv = (tile + vec2(0.5, 0.25 + 0.5 * row)) / ceil(gridSize / exp2(power));
    if (power < 0.5) return texture(cells, uv);
    if (power < 1.5) return texture(cells1, uv);
    if (power < 2.5) return texture(cells2, uv);
    if (power < 3.5) return texture(cells3, uv);
    return texture(cells4, uv);
}

float coverage(vec2 local, float index, float power) {
    if (index < 0.5)
        return 0.0;
    if (power < 0.5) {
        float x = clamp(local.x, tileInset, 1.0 - tileInset);
        return texture(atlas, vec2((index + x) * invColumns, local.y)).r;
    }
    // Stay clear of the neighboring glyph on the mip level in use.
    float inset = max(1.0 / 64.0, tileInset / exp2(power));
    float x = clamp(local.x, inset, 1.0 - inset);
    return texture(atlasLarge, vec2((index + x) * invColumns, local.y)).r;
}

// Draw one cell. "scramble" 1 shows random characters, 0 the settled one.
vec3 drawCell(vec2 grid, float power, float scramble, float fresh) {
    vec2 scaled = grid / exp2(power);
    vec2 tile = floor(scaled);
    vec4 data = fetchCell(tile, 0.0, power);
    float index = floor(data.a * 255.0 + 0.5);
    float noise = 0.0;

    if (scramble > 0.0) {
        float phase = hash12(tile + seed + power * 7.3);
        float tick = floor(elapsed * 16.0 + phase * 8.0);
        float pick = hash12(tile + vec2(tick * 1.37 + seed, power * 3.1));
        if (hash12(tile * 1.7 + seed + power) < scramble) {
            float low = levels * 0.30;
            if (index < low) {
                // Empty areas glitter with small characters that die away.
                noise = scramble;
                index = 1.0 + floor(pick * low);
            } else if (index < levels) {
                index = clamp(index + floor((pick - 0.5) * levels * 0.35), low, levels - 1.0);
            }
        }
    }

    vec3 text = data.rgb * data.rgb;
    vec3 paper = fetchCell(tile, 1.0, power).rgb;
    paper *= paper;
    if (inverted > 0.5) {
        text = mix(text, min(text, 0.45 * paper), noise);
    } else {
        text = mix(text, max(text, vec3(0.16) + 1.2 * paper), noise);
        text = min(vec3(1.0), text * (1.0 + 0.6 * fresh) + 0.10 * fresh);
    }
    return mix(paper, text, coverage(scaled - tile, index, power));
}

// Oversized characters sweep in from the right, then every step halves them.
// Finer cells grow over the coarser ones, brightest first, scramble briefly
// and settle before the next step starts.
vec4 renderBuildUp(vec2 grid, float u) {
    vec3 light = vec3(0.0);
    float covered = 0.0;
    float stage = 1.0 / (steps + 1.0);

    for (int i = 0; i <= 4; ++i) {
        float power = float(i);
        float start = (steps - power) * stage;
        if (power > steps || u <= start || covered > 0.995)
            continue;
        float age = (u - start) / stage;
        vec2 tile = floor(grid / exp2(power));
        vec2 place = (tile + 0.5) / ceil(gridSize / exp2(power));
        vec3 average = mix(fetchCell(tile, 1.0, power).rgb, fetchCell(tile, 0.0, power).rgb, 0.4);
        float bright = dot(average, vec3(0.299, 0.587, 0.114));
        float order = 0.58 * (1.0 - place.x)
                      + 0.26 * valueNoise(place * vec2(9.0, 5.0) + seed)
                      + 0.16 * hash12(tile + seed + power * 11.0)
                      - 0.30 * smoothstep(0.45, 0.9, bright);
        float arrive = 0.46 * clamp(order, 0.0, 1.0);
        float shown = smoothstep(arrive, arrive + 0.09, age);
        if (shown <= 0.0)
            continue;
        float settle = arrive + 0.10 + 0.30 * hash12(tile + seed * 1.3 + power);
        float scramble = 1.0 - smoothstep(settle, settle + 0.14, age);
        float fresh = 1.0 - smoothstep(arrive, arrive + 0.22, age);
        light += (1.0 - covered) * shown * drawCell(grid, power, scramble, fresh);
        covered += (1.0 - covered) * shown;
    }
    return vec4(light, covered);
}

// Each large cell shatters into quarters at its own time.
vec4 renderQuadtree(vec2 grid, float u) {
    float stage = 0.62 / steps;
    vec2 root = floor(grid / exp2(steps));
    float order = 0.5 * valueNoise(root * 0.28 + seed) + 0.5 * hash12(root + seed);
    float appear = order * 0.26;
    float shown = smoothstep(appear, appear + 0.08, u);
    if (shown <= 0.0)
        return vec4(0.0);

    float power = steps;
    float born = appear;
    for (int i = 0; i < 4; ++i) {
        float parent = steps - float(i);
        if (parent < 0.5)
            break;
        vec2 tile = floor(grid / exp2(parent));
        float when = 0.32 + (float(i) + 0.85 * hash12(tile + seed + parent * 5.7)) * stage * 0.9;
        when = max(when, born + 0.06);
        if (u < when)
            break;
        power = parent - 1.0;
        born = when;
    }
    float age = u - born;
    float scramble = 1.0 - smoothstep(0.02, 0.09, age);
    vec3 light = drawCell(grid, power, u > 0.97 ? 0.0 : scramble, 1.0 - smoothstep(0.0, 0.07, age));
    return vec4(light * shown, shown);
}

void main() {
    float u = clamp(progress, 0.0, 1.0);
    if (u <= 0.0001) {
        fragColor = vec4(0.0);
        return;
    }
    vec2 grid = qt_TexCoord0 * gridSize;
    vec4 result = transitionStyle < 0.5 ? renderBuildUp(grid, u) : renderQuadtree(grid, u);
    vec3 color = sqrt(min(result.rgb / max(result.a, 1e-4), 1.0));
    if (scanlines > 0.5)
        color *= 0.95 + 0.05 * cos(qt_TexCoord0.y * resolution.y * 1.5707963);
    fragColor = vec4(color * result.a, result.a) * qt_Opacity;
}
