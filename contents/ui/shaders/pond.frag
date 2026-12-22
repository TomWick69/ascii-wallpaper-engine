#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float restart;
    float brushRadius;
    vec2 resolution;
    vec2 texel;
    vec4 wave;        // x: (speed / pitch)^2 * dt, y: dt, z: damping, w: smoothing
    vec4 stroke;      // xy: start, zw: delta
    vec4 strokeData;  // x: 1 / travel^2 (0 if stationary), y: depth, z: grip
    vec4 drop;        // xy: center, z: radius, w: depth (0 if none)
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D history;

// A dent with a raised rim. The two volumes cancel, so the water level never
// drifts and only a clean ring travels outward.
float dent(float d2, float radius) {
    float q = min(1.0, d2 / (radius * radius));
    return (4.0 * q - 1.0) * (1.0 - q) * (1.0 - q);
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 pos = uv * resolution;
    if (pos.x < pondBounds.x || pos.x > pondBounds.z
            || pos.y < pondBounds.y || pos.y > pondBounds.w) {
        fragColor = vec4(0.0);
        return;
    }

    // R: height, G: vertical speed per second, BA: slope for the later passes.
    float height = 0.0;
    float speed = 0.0;
    vec2 slope = vec2(0.0);
    if (restart < 0.5) {
        vec2 center = texture(history, uv).rg;
        vec2 h = 0.5 * texel;
        // Four bilinear taps read all nine texels. Including the diagonals
        // keeps rings round, where a 5-point stencil turns them into diamonds.
        vec2 tl = texture(history, uv - h).rg;
        vec2 tr = texture(history, uv + vec2(h.x, -h.y)).rg;
        vec2 bl = texture(history, uv + vec2(-h.x, h.y)).rg;
        vec2 br = texture(history, uv + h).rg;
        vec2 sum = tl + tr + bl + br;

        speed = mix(center.g, 0.25 * sum.g, wave.w);
        speed = (speed + wave.x * (sum.r - 4.0 * center.r)) * wave.z;
        height = center.r + speed * wave.y;
        slope = vec2(tr.r + br.r - tl.r - bl.r, bl.r + br.r - tl.r - tr.r);
    }

    // The pointer is a hull: it holds the water down along the entire segment
    // it swept, however few frames that took. Moving faster than the waves
    // piles them up into a V behind it.
    if (strokeData.x > 0.0) {
        vec2 offset = pos - stroke.xy;
        offset -= stroke.zw * clamp(dot(offset, stroke.zw) * strokeData.x, 0.0, 1.0);
        float d2 = dot(offset, offset);
        if (d2 < brushRadius * brushRadius) {
            float grip = strokeData.z * smoothstep(1.0, 0.7, sqrt(d2) / brushRadius);
            height = mix(height, dent(d2, brushRadius) * strokeData.y, grip);
            speed *= 1.0 - grip;
        }
    }
    if (drop.w > 0.0) {
        vec2 offset = pos - drop.xy;
        height += dent(dot(offset, offset), drop.z) * drop.w;
    }
    fragColor = vec4(height, speed, slope);
}
