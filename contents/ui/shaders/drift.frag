#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float brushRadius;
    float restart;
    float speed;
    vec2 resolution;
    vec2 gridSize;
    vec4 stroke;
    vec4 spring;
};
layout(binding = 1) uniform sampler2D history;
layout(binding = 2) uniform sampler2D water;

void main() {
    // One offset and velocity per glyph, both measured in cell units.
    vec2 uv = qt_TexCoord0;
    vec4 state = vec4(0.0);
    vec2 swell = vec2(0.0);
    if (restart < 0.5) {
        state = texture(history, uv);
        swell = texture(water, uv).ba * vec2(0.82, 0.58);
    }
    vec2 pitch = resolution / gridSize;
    vec2 error = state.xy - swell;
    vec2 offset = swell + spring.x * error + spring.y * state.zw;
    vec2 velocity = spring.z * error + spring.w * state.zw;

    vec2 path = stroke.zw - stroke.xy;
    float travel = length(path);
    if (travel > 0.0) {
        vec2 tangent = path / travel;
        vec2 normal = vec2(-tangent.y, tangent.x);
        vec2 d = uv * resolution - stroke.xy;
        d -= tangent * clamp(dot(d, tangent), 0.0, travel);
        float radius = max(brushRadius, 1.6 * pitch.y);
        float weight = 1.0 - smoothstep(0.0, radius, length(d));

        // Part to each side of the stroke. A little forward momentum carries
        // the two banks along with the pointer before they settle back.
        float side = dot(d, normal) >= 0.0 ? 1.0 : -1.0;
        vec2 across = normalize(normal / pitch) * side;
        float force = mix(0.62, 1.0, smoothstep(30.0, 750.0, speed));
        vec2 push = (across + 0.14 * tangent) * force * weight;
        if (dot(offset, push) < dot(push, push)) {
            float contact = smoothstep(0.0, 80.0, speed);
            offset = mix(offset, push, 0.52 * contact);
            velocity = mix(velocity, 14.0 * push, 0.84 * contact);
        }
    }
    // A glyph can overlap adjacent tiles but never jump past one.
    fragColor = vec4(clamp(offset, vec2(-0.96), vec2(0.96)), velocity);
}
