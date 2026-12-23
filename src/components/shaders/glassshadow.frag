#version 440
// The drop shadow around a glass surface (components/GlassShadow.qml), drawn
// only outside it: translucent glass over a filled shadow would go murky.
// Two CSS-style shadows (blur, y) in one pass, no offscreen texture.
// Compile after a change (qtshadertools):
//   qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o glassshadow.frag.qsb glassshadow.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    float margin;
    vec2 size;
    vec4 shape; // blur, y of each shadow
    vec4 color0;
    vec4 color1;
};

float edge(vec2 p, vec2 b) {
    vec2 q = abs(p) - b + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec4 shadow(vec2 p, vec2 b, float blur, float y, vec4 color) {
    float d = edge(p - vec2(0.0, y), b);
    // About a gaussian of sigma blur / 2, let down to nothing at the margin.
    float a = 1.0 / (1.0 + exp(3.4 * d / max(blur, 0.5)));
    return color * a * (1.0 - smoothstep(0.6 * margin, margin, edge(p, b)));
}

void main() {
    vec2 p = (qt_TexCoord0 - 0.5) * size;
    vec2 b = 0.5 * size - margin;
    float d = edge(p, b);
    float outside = smoothstep(-0.5, 0.5, d / max(fwidth(d), 1e-4));
    vec4 s = shadow(p, b, shape.x, shape.y, color0);
    vec4 t = shadow(p, b, shape.z, shape.w, color1);
    fragColor = (t + s * (1.0 - t.a)) * outside * qt_Opacity;
}
