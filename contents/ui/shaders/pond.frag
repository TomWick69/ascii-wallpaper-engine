#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float brushRadius;
    float damping;
    float restart;
    vec2 resolution;
    vec2 texel;
    vec4 stroke;
};
layout(binding = 1) uniform sampler2D history;

void main() {
    vec2 uv = qt_TexCoord0;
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
    vec2 delta = stroke.zw - stroke.xy;
    float travel2 = dot(delta, delta);
    if (travel2 > 0.0) {
        vec2 offset = uv * resolution - stroke.xy;
        offset -= delta * clamp(dot(offset, delta) / travel2, 0.0, 1.0);
        float q = min(1.0, dot(offset, offset) / (brushRadius * brushRadius));
        float pressure = (1.0 - 4.0 * q) * (1.0 - q) * (1.0 - q);
        heights.x -= pressure * min(1.0, sqrt(travel2) / (resolution.x * texel.x));
    }

    // Store a bounded normal in BA so the full-size pass needs only one read.
    fragColor = vec4(heights, slope * inversesqrt(1.0 + dot(slope, slope)));
}
