#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float restart;
    vec2 resolution;
    vec4 stroke;       // xy: start, zw: unit tangent
    vec4 strokeParams; // x: travel, y: radius, z: radius^2, w: contact
    vec4 strokePush;   // xy: acrossUnit * force, zw: 0.14 * tangent * force
    vec4 spring;
    vec4 pondBounds;
};
layout(binding = 1) uniform sampler2D history;
layout(binding = 2) uniform sampler2D water;

void main() {
    // One offset and velocity per glyph, both measured in cell units.
    vec2 uv = qt_TexCoord0;
    vec2 pos = uv * resolution;
    if (pos.x < pondBounds.x || pos.x > pondBounds.z
            || pos.y < pondBounds.y || pos.y > pondBounds.w) {
        fragColor = vec4(0.0);
        return;
    }

    vec4 state = vec4(0.0);
    vec2 swell = vec2(0.0);
    if (restart < 0.5) {
        state = texture(history, uv);
        swell = texture(water, uv).ba * vec2(0.82, 0.58);
    }
    vec2 error = state.xy - swell;
    vec2 offset = swell + spring.x * error + spring.y * state.zw;
    vec2 velocity = spring.z * error + spring.w * state.zw;

    if (strokeParams.x > 0.0) {
        vec2 tangent = stroke.zw;
        vec2 d = pos - stroke.xy;
        d -= tangent * clamp(dot(d, tangent), 0.0, strokeParams.x);
        float d2 = dot(d, d);
        if (d2 < strokeParams.z) {
            float weight = 1.0 - smoothstep(0.0, strokeParams.y, sqrt(d2));
            // Part to each side of the stroke. A little forward momentum carries
            // the two banks along with the pointer before they settle back.
            float side = (d.y * tangent.x - d.x * tangent.y) >= 0.0 ? 1.0 : -1.0;
            vec2 push = (strokePush.xy * side + strokePush.zw) * weight;
            if (dot(offset, push) < dot(push, push)) {
                offset = mix(offset, push, 0.52 * strokeParams.w);
                velocity = mix(velocity, 14.0 * push, 0.84 * strokeParams.w);
            }
        }
    }
    // A glyph can overlap adjacent tiles but never jump past one.
    fragColor = vec4(clamp(offset, vec2(-0.96), vec2(0.96)), velocity);
}
