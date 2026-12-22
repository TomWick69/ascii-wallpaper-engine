#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 resolution;
    vec2 invGridSize;
    vec2 sway;       // cells moved per unit of water slope
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D drift;
layout(binding = 2) uniform sampler2D water;

// Parting plus refraction by the passing wave. A glyph can overlap adjacent
// tiles but never jump past one.
vec2 displacement(vec2 uv) {
    vec2 slope = texture(water, uv).ba;
    float steep = length(slope);
    // Must match glyphs_pond.frag: ripples too shallow to see count as calm.
    slope *= max(0.0, steep - 0.06) / (max(steep, 0.06) * sqrt(1.0 + steep * steep));
    vec2 shift = texture(drift, uv).xy;
    shift -= clamp(shift, vec2(-0.03), vec2(0.03));
    return clamp(shift + slope * sway, vec2(-0.96), vec2(0.96));
}

// Pack each cell's displacement in RG alongside the maximum |displacement|
// across its 3x3 neighborhood in BA so the full-resolution pass can skip
// impossible neighbor lookups without approximating the wake.
void main() {
    vec2 uv = qt_TexCoord0;
    vec2 pos = uv * resolution;
    if (pos.x < pondBounds.x || pos.x > pondBounds.z
            || pos.y < pondBounds.y || pos.y > pondBounds.w) {
        fragColor = vec4(0.0);
        return;
    }

    vec2 center = displacement(uv);
    vec2 reach = abs(center);
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            if (x != 0 || y != 0)
                reach = max(reach, abs(displacement(uv + vec2(float(x), float(y)) * invGridSize)));
        }
    }
    fragColor = vec4(center, reach);
}
