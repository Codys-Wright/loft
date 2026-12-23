#version 440
// Neutral glass (components/GlassMaterial.qml) in one pass, no offscreen
// texture: the fill with its lens edge, lift, sheen, rim, hairline and light,
// and the shadow outside it. A client can't read what is behind its window,
// so this bends nothing: near the edge the fill thins out and the compositor's
// blur comes through brighter, which reads as thick glass.
// Compile after a change (nix/checks.nix `shaders` fails when it's stale):
//   qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o glass.frag.qsb glass.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    float margin; // room for the shadow around the surface
    vec2 size;
    vec4 shape;   // blur, y of each shadow
    vec4 color0;
    vec4 color1;
    vec4 fill;
    vec4 hairline;
    vec4 edgeTop;
    vec4 rim;
    vec4 specular;
    vec4 sheen;
    vec4 optics;  // band px, fill left at the edge 0..1, lift, edge light
};

float edge(vec2 p, vec2 b) {
    vec2 q = abs(p) - b + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec2 normal(vec2 p, vec2 b) {
    vec2 q = abs(p) - b + radius;
    vec2 n = q.x > 0.0 && q.y > 0.0 ? normalize(q) : q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
    return n * vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
}

vec4 over(vec4 top, vec4 under) {
    return top + under * (1.0 - top.a);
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
    float px = max(fwidth(d), 1e-4);
    float outside = smoothstep(-0.5, 0.5, d / px);
    vec4 around = vec4(0.0);
    vec4 glass = vec4(0.0);

    if (outside > 0.0 && margin > 0.0)
        around = over(shadow(p, b, shape.z, shape.w, color1), shadow(p, b, shape.x, shape.y, color0));
    if (outside < 1.0) {
        float depth = max(-d, 0.0);
        float down = p.y + b.y;
        vec2 n = normal(p, b);
        // Whole again in the last 2 px, where the blur region's edge (whole
        // pixels, no antialiasing) would show as steps on a round corner.
        float lens = max(smoothstep(0.0, optics.x, depth), 0.85 * (1.0 - smoothstep(1.5, 3.5, depth)));
        glass = fill * mix(optics.y, 1.0, lens);
        // Lift: as much white as the text can spare, more toward the top.
        glass = over(vec4(optics.z * mix(1.0, 0.45, down / (2.0 * b.y))), glass);
        float s = clamp(1.0 - down / min(b.y, 20.0), 0.0, 1.0);
        glass = over(sheen * s * s, glass);
        // Light from the upper left, and its echo from inside at the far edge.
        float l = dot(n, vec2(-0.45, -0.893));
        glass = over(vec4(optics.w * exp(-depth / 3.2) * (l > 0.0 ? l : -0.55 * l)), glass);
        float line = clamp((depth - 1.0) / px + 0.5, 0.0, 1.0);   // inside the hairline
        float line2 = clamp((depth - 2.0) / px + 0.5, 0.0, 1.0);
        glass = over(rim * line * (1.0 - line2), glass);
        glass = over(specular * line * (1.0 - line2) * smoothstep(0.3, 1.0, -n.y), glass);
        glass = over(mix(hairline, edgeTop, smoothstep(0.35, 1.0, -n.y)) * (1.0 - line), glass);
    }
    fragColor = mix(glass, around, outside) * qt_Opacity;
}
