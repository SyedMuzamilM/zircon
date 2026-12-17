#version 300 es
precision highp float;

layout(location=0) in vec4 rect;
layout(location=1) in vec4 clipRect;
layout(location=2) in vec4 tint;
layout(location=3) in vec4 atlasRect;
layout(location=4) in vec4 params;
uniform vec2 viewport;
out vec2 point;
out vec2 uv;
flat out vec4 clip;
flat out vec4 color;
flat out vec4 mode;
flat out vec4 shape;
flat out vec4 segment;

void main() {
    vec2 corner = vec2(gl_VertexID & 1, gl_VertexID >> 1);
    point = rect.xy + corner * rect.zw;
    uv = atlasRect.xy + corner * atlasRect.zw;
    clip = clipRect;
    color = tint;
    mode = params;
    shape = rect;
    segment = atlasRect;
    gl_Position = vec4(point / viewport * vec2(2., -2.) + vec2(-1., 1.), 0., 1.);
}
