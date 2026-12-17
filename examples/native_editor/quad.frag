#version 300 es
precision highp float;
uniform sampler2D atlas;
in vec2 point;
in vec2 uv;
flat in vec4 clip;
flat in vec4 color;
flat in vec4 mode;
flat in vec4 shape;
flat in vec4 segment;
out vec4 pixel;

void main() {
    if (any(lessThan(point, clip.xy)) || any(greaterThanEqual(point, clip.xy + clip.zw))) discard;
    float alpha = color.a;
    if (mode.x == 1.) {
        alpha *= texture(atlas, uv).r;
    } else if (mode.x == 2.) {
        vec2 d = segment.zw - segment.xy;
        float t = clamp(dot(point - segment.xy, d) / max(dot(d,d), .0001), 0., 1.);
        alpha *= clamp(mode.y + .5 - length(point - segment.xy - t * d), 0., 1.);
    } else if (mode.y > 0.) {
        float radius = min(mode.y, min(shape.z, shape.w) * .5);
        vec2 q = abs(point - shape.xy - shape.zw * .5) - shape.zw * .5 + radius;
        alpha *= clamp(radius + .5 - length(max(q, 0.)) - min(max(q.x, q.y), 0.), 0., 1.);
    }
    pixel = vec4(color.rgb * alpha, alpha);
}
