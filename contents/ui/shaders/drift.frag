#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float restart;
    vec2 resolution;
    vec4 stroke;       // xy: start, zw: unit tangent
    vec4 strokeParams; // x: travel, y: radius, z: softness of the center line, w: grip
    vec4 strokePush;   // xy: sideways push, zw: forward drag, both in cells
    vec4 spring;
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D history;

// How far the pointer has parted each glyph from its home, and how fast it is
// moving, in cell units. The ripples are added later: running them through
// these slow springs as well would filter them out.
void main() {
    vec2 uv = qt_TexCoord0;
    vec2 pos = uv * resolution;
    if (pos.x < pondBounds.x || pos.x > pondBounds.z
            || pos.y < pondBounds.y || pos.y > pondBounds.w) {
        fragColor = vec4(0.0);
        return;
    }

    vec4 state = restart < 0.5 ? texture(history, uv) : vec4(0.0);
    vec2 offset = spring.x * state.xy + spring.y * state.zw;
    vec2 velocity = spring.z * state.xy + spring.w * state.zw;

    if (strokeParams.x > 0.0) {
        vec2 tangent = stroke.zw;
        vec2 d = pos - stroke.xy;
        d -= tangent * clamp(dot(d, tangent), 0.0, strokeParams.x);
        float q = dot(d, d) / (strokeParams.y * strokeParams.y);
        if (q < 1.0) {
            // Ease through the center line instead of tearing along it.
            float across = d.y * tangent.x - d.x * tangent.y;
            float side = across / sqrt(across * across + strokeParams.z * strokeParams.z);
            float weight = (1.0 - q) * (1.0 - q);
            vec2 push = (strokePush.xy * side + strokePush.zw) * weight;
            if (dot(offset, push) < dot(push, push)) {
                float grip = strokeParams.w * smoothstep(0.0, 0.25, weight);
                offset = mix(offset, push, grip);
                velocity = mix(velocity, 5.0 * push, grip);
            }
        }
    }
    fragColor = vec4(offset, velocity);
}
