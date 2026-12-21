#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 resolution;
    vec2 invGridSize;
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D drift;

// Pack each cell's own displacement in RG alongside the maximum |displacement|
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

    vec2 center = texture(drift, uv).xy;
    vec2 reach = abs(center);
    vec2 dx = vec2(invGridSize.x, 0.0);
    vec2 dy = vec2(0.0, invGridSize.y);
    reach = max(reach, abs(texture(drift, uv - dx - dy).xy));
    reach = max(reach, abs(texture(drift, uv      - dy).xy));
    reach = max(reach, abs(texture(drift, uv + dx - dy).xy));
    reach = max(reach, abs(texture(drift, uv - dx     ).xy));
    reach = max(reach, abs(texture(drift, uv + dx     ).xy));
    reach = max(reach, abs(texture(drift, uv - dx + dy).xy));
    reach = max(reach, abs(texture(drift, uv      + dy).xy));
    reach = max(reach, abs(texture(drift, uv + dx + dy).xy));
    fragColor = vec4(center, reach);
}
