// Shared by every transition_*.frag, which only defines
//     vec3 transition(vec2 grid, float t)
// "grid" is a position in character cells and t runs from 0 to 1 in both
// directions. Combine before() and after(); colors are light (gamma 2), so
// adding glow just works. This runs for every pixel of every frame: draw only
// the picture that shows, and return early where nothing happens.
//
// Define COARSE_CELLS or LARGE_GLYPHS first to use cells1 to cells4 or glyphs
// that are drawn larger than usual. AsciiView.qml has to provide them.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 accent;      // color of glow in the monochrome modes, alpha 0 in truecolor
    vec2 resolution;  // logical pixels
    vec2 gridSize;
    vec2 margin;      // how far the grid hangs over the screen, in cells
    float cellPixels; // cell height in device pixels
    float invColumns;
    float tileInset;
    float levels;
    float inverted;
    float scanlines;
    float progress;
    float elapsed;    // seconds
    float outgoing;   // 1: from ASCII to the normal wallpaper
    float steps;      // how many times the grid can double, 1 to 4
    float seed;
};
layout(binding = 1) uniform sampler2D cells;      // the ASCII picture
layout(binding = 2) uniform sampler2D atlas;      // scaled to its cells
layout(binding = 3) uniform sampler2D backdrop;   // the other picture
#ifdef LARGE_GLYPHS
layout(binding = 4) uniform sampler2D atlasLarge; // full size, mipmapped
#endif
#ifdef COARSE_CELLS
// The ASCII picture with characters 2, 4, 8 and 16 times as large.
layout(binding = 5) uniform sampler2D cells1;
layout(binding = 6) uniform sampler2D cells2;
layout(binding = 7) uniform sampler2D cells3;
layout(binding = 8) uniform sampler2D cells4;
#endif

const float PI = 3.14159265;

vec3 transition(vec2 grid, float t);

// Each axis is scrambled on its own, so neighbors share most of the work.
float hash12(vec2 p) {
    p = fract(p * vec2(0.1031, 0.1137));
    p *= p + vec2(33.33, 47.17);
    return fract((p.x + p.y) * (1.31 * p.x + 0.73 * p.y));
}

float valueNoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = p - i;
    f *= f * (3.0 - 2.0 * f);
    vec2 x = fract(vec2(i.x, i.x + 1.0) * 0.1031);
    vec2 y = fract(vec2(i.y, i.y + 1.0) * 0.1137);
    x *= x + 33.33;
    y *= y + 47.17;
    vec4 corners = fract((x.xyxy + y.xxyy) * (1.31 * x.xyxy + 0.73 * y.xxyy));
    vec2 rows = mix(corners.xz, corners.yw, f.x);
    return mix(rows.x, rows.y, f.y);
}

float easeOut(float x) {
    x = 1.0 - clamp(x, 0.0, 1.0);
    return 1.0 - x * x * x;
}

float easeInOut(float x) {
    x = clamp(x, 0.0, 1.0);
    return x * x * x * (x * (6.0 * x - 15.0) + 10.0);
}

// Cells are twice as tall as wide. These convert to square units and back,
// centered, with the screen edges at y = -1 and 1.
vec2 toSquare(vec2 grid) {
    return (2.0 * grid - gridSize) * vec2(0.5, 1.0) / gridSize.y;
}

vec2 fromSquare(vec2 p) {
    return 0.5 * (p * gridSize.y * vec2(2.0, 1.0) + gridSize);
}

// In device pixels. Unlike gl_FragCoord it is the same when drawn to a texture.
float pixelRow() {
    return qt_TexCoord0.y * gridSize.y * cellPixels;
}

bool offScreen(vec2 grid) {
    return any(lessThan(grid, vec2(0.0))) || any(greaterThanEqual(grid, gridSize));
}

// Two rows per cell: 0 holds the glyph's color and index, 1 the tile's color.
// The cells of "power" 1 are twice as large, those of 2 four times, and so on.
vec4 fetchCell(vec2 tile, float row, float power) {
    vec2 at = tile + vec2(0.5, 0.25 + 0.5 * row);
#ifdef COARSE_CELLS
    if (power > 0.5) {
        vec2 uv = at / ceil(gridSize / exp2(power));
        if (power < 1.5) return texture(cells1, uv);
        if (power < 2.5) return texture(cells2, uv);
        if (power < 3.5) return texture(cells3, uv);
        return texture(cells4, uv);
    }
#endif
    return texture(cells, at / gridSize);
}

// How much of this spot a glyph covers. "size" is its scale on screen.
float glyph(vec2 local, float index, float size) {
    if (index < 0.5)
        return 0.0;
    float exact = 0.0;
#ifdef LARGE_GLYPHS
    if (size < 1.2)
#endif
        exact = texture(atlas, vec2((index + clamp(local.x, tileInset, 1.0 - tileInset)) * invColumns, local.y)).r;
#ifdef LARGE_GLYPHS
    if (size > 1.01) {
        // Stay clear of the neighboring glyph on the mip level in use.
        float lod = max(0.0, log2(128.0 / (cellPixels * size)));
        float inset = max(1.0 / 64.0, exp2(lod) / 128.0);
        vec2 uv = vec2((index + clamp(local.x, inset, 1.0 - inset)) * invColumns, local.y);
        exact = mix(exact, textureLod(atlasLarge, uv, lod).r, min(1.0, (size - 1.0) * 5.0));
    }
#endif
    return exact;
}

// A random character that changes with "tick".
float anyGlyph(vec2 cell, float tick) {
    return 1.0 + floor(hash12(cell + vec2(tick * 1.37 + seed, tick * 0.71)) * (levels - 1.001));
}

// Draws a cell from its two rows. "scramble" 1 shows random characters, 0 the
// settled one, "fresh" lights it up, "size" is its scale on screen.
vec3 drawCell(vec2 local, vec2 tile, vec4 data, vec3 paper, float scramble, float fresh, float size) {
    float index = floor(data.a * 255.0 + 0.5);
    vec3 text = data.rgb * data.rgb;
    paper *= paper;

    if (scramble > 0.0 && hash12(tile * 1.7 + seed + size) < scramble) {
        float tick = floor(elapsed * 16.0 + hash12(tile + seed + size * 7.3) * 8.0);
        float pick = hash12(tile + vec2(tick * 1.37 + seed, size * 3.1));
        float low = levels * 0.30;
        if (index < low) {
            // Empty areas glitter with small characters that die away.
            index = 1.0 + floor(pick * low);
            text = mix(text, inverted > 0.5 ? min(text, 0.45 * paper) : max(text, vec3(0.16) + 1.2 * paper), scramble);
        } else if (index < levels) {
            index = clamp(index + floor((pick - 0.5) * levels * 0.35), low, levels - 1.0);
        }
    }
    if (inverted < 0.5)
        text = min(vec3(1.0), text * (1.0 + 0.6 * fresh) + 0.10 * fresh);
    vec3 light = mix(paper, text, glyph(local, index, size));
    if (scanlines > 0.5) {
        float line = 0.95 + 0.05 * cos(qt_TexCoord0.y * resolution.y * 0.5 * PI);
        light *= line * line;
    }
    return light;
}

vec3 asciiPicture(vec2 grid, float scramble, float fresh, float zoom) {
    if (offScreen(grid))
        return vec3(0.0);
    vec2 tile = floor(grid);
    return drawCell(grid - tile, tile, fetchCell(tile, 0.0, 0.0), fetchCell(tile, 1.0, 0.0).rgb, scramble, fresh, zoom);
}

vec3 plainPicture(vec2 grid) {
    if (offScreen(grid))
        return vec3(0.0);
    vec3 color = texture(backdrop, clamp(grid, margin, gridSize - margin) / gridSize).rgb;
    return color * color;
}

// The two pictures at any position. Scramble and fresh only affect characters.
vec3 before(vec2 grid) {
    return outgoing > 0.5 ? asciiPicture(grid, 0.0, 0.0, 1.0) : plainPicture(grid);
}

vec3 after(vec2 grid, float scramble, float fresh, float zoom) {
    return outgoing > 0.5 ? plainPicture(grid) * (1.0 + 0.5 * fresh) : asciiPicture(grid, scramble, fresh, zoom);
}

vec3 after(vec2 grid) {
    return after(grid, 0.0, 0.0, 1.0);
}

// A color for glow and sparks, which follows the text color in monochrome modes.
vec3 glowColor(vec3 standard) {
    return mix(standard, accent.rgb * accent.rgb, accent.a);
}

void main() {
    vec2 grid = qt_TexCoord0 * gridSize;
    vec3 light;
    if (progress <= 0.0)
        light = before(grid);
    else if (progress >= 1.0)
        light = after(grid);
    else
        light = transition(grid, progress);
    fragColor = vec4(sqrt(clamp(light, 0.0, 1.0)), 1.0) * qt_Opacity;
}
