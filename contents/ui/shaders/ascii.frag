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
    float gammaValue;
    vec2 gridSize;
};
layout(binding = 1) uniform sampler2D media;

const vec3 luma = vec3(0.2126, 0.7152, 0.0722);

// Sample the four 2x2 sub-texels inside this cell so edge strokes only land
// on cells an edge truly crosses, without bleeding a halo onto neighbors.
vec2 cellGradient(vec2 uv) {
    vec2 q = 0.25 / gridSize;
    float tl = dot(texture(media, uv + vec2(-q.x, -q.y)).rgb, luma);
    float tr = dot(texture(media, uv + vec2( q.x, -q.y)).rgb, luma);
    float bl = dot(texture(media, uv + vec2(-q.x,  q.y)).rgb, luma);
    float br = dot(texture(media, uv + vec2( q.x,  q.y)).rgb, luma);
    return vec2((tr + br) - (tl + bl), (bl + br) - (tl + tr)) * 0.5;
}

// Bayer's 2x2 seed, expanded least significant coordinate bits first.
// Floating point arithmetic also works on the GLSL ES 100 qsb target.
float seed(vec2 p) {
    vec2 b = mod(floor(p), 2.0);
    return 2.0 * abs(b.x - b.y) + b.y;
}

float threshold(vec2 cell) {
    float rank = 4.0 * seed(cell) + seed(cell * 0.5);
    if (ditherMode > 1.5)
        return (4.0 * rank + seed(cell * 0.25) + 0.5) / 64.0 - 0.5;
    return (rank + 0.5) / 16.0 - 0.5;
}

void main() {
    vec2 cell = floor(qt_TexCoord0 * gridSize);
    vec2 uv = (cell + 0.5) / gridSize;
    // The input has two texels per cell on each axis. Linear filtering at
    // their midpoint averages all four samples in a single texture lookup.
    vec3 rgb = texture(media, uv).rgb;
    rgb = clamp((rgb - 0.5) * contrast + 0.5 + brightness, 0.0, 1.0);
    rgb = pow(rgb, vec3(1.0 / max(gammaValue, 0.1)));
    float value = dot(rgb, luma) * (levels - 1.0);
    if (ditherMode > 0.5)
        value += threshold(cell) * ditherStrength;
    float index = clamp(floor(value + 0.5), 0.0, levels - 1.0);

    if (edgeStrength > 0.0) {
        vec2 g = cellGradient(uv);
        if (length(g) * sqrt(edgeStrength) > 0.55) {
            // The stroke follows the tangent. Correct for 1:2 cell spacing.
            g.y *= 0.5;
            vec2 a = abs(g);
            float stroke = g.x * g.y > 0.0 ? 0.0 : 1.0;
            if (a.x > 2.4142 * a.y) stroke = 2.0;
            if (a.y > 2.4142 * a.x) stroke = 3.0;
            index = levels + stroke;
        }
    }
    // This intermediate RGBA8 target stores data. Blending is disabled.
    fragColor = vec4(rgb, index / 255.0);
}
