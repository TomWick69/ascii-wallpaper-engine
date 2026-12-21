#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float damping;
    float restart;
    vec2 resolution;
    vec2 texel;
    vec2 brushData;   // x: r^2, y: 1 / r^2
    vec4 stroke;      // xy: start, zw: end
    vec4 strokeData;  // xy: delta, z: 1 / travel^2 (0 if stationary), w: amp
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D history;

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 pos = uv * resolution;
    if (pos.x < pondBounds.x || pos.x > pondBounds.z
            || pos.y < pondBounds.y || pos.y > pondBounds.w) {
        fragColor = vec4(0.0);
        return;
    }

    vec2 heights = vec2(0.0);
    vec2 slope = vec2(0.0);
    if (restart < 0.5) {
        vec2 center = texture(history, uv).rg;
        float l = texture(history, uv - vec2(texel.x, 0.0)).r;
        float r = texture(history, uv + vec2(texel.x, 0.0)).r;
        float t = texture(history, uv - vec2(0.0, texel.y)).r;
        float b = texture(history, uv + vec2(0.0, texel.y)).r;

        // Damped 2D wave equation. RG stores two successive heights.
        // The squared Courant number stays below the 0.5 stability limit.
        float laplacian = l + r + t + b - 4.0 * center.x;
        heights = damping * vec2(2.0 * center.x - center.y + 0.41 * laplacian, center.x);
        slope = vec2(r - l, b - t);
    }

    // Sweep the entire segment between samples, even when frames are skipped.
    // The outer ridge balances the depression under the pointer.
    if (strokeData.z > 0.0) {
        vec2 offset = pos - stroke.xy;
        offset -= strokeData.xy * clamp(dot(offset, strokeData.xy) * strokeData.z, 0.0, 1.0);
        float d2 = dot(offset, offset);
        if (d2 < brushData.x) {
            float q = d2 * brushData.y;
            float invQ = 1.0 - q;
            heights.x -= (1.0 - 4.0 * q) * invQ * invQ * strokeData.w;
        }
    }

    // Store a bounded normal in BA so the downstream pass needs only one read.
    float s2 = dot(slope, slope);
    vec2 normal = s2 > 0.0 ? slope * inversesqrt(1.0 + s2) : vec2(0.0);
    fragColor = vec4(heights, normal);
}
