//! An instanced OpenGL ES 3 renderer for the editor's committed Zircon scene.
//! One batch, one texture and a persistent, bounded glyph cache. This is not
//! the full workspace renderer: unsupported scene items fail explicitly.

const std = @import("std");
const c = @import("platform");
const ui = @import("zircon_ui");
const atlas_size = 1024;
const cell = 32;
const per_row = atlas_size / cell;
const Vec = [4]f32;
const Quad = extern struct {
    rect: Vec,
    clip: Vec,
    color: Vec,
    uv: Vec = @splat(0),
    params: Vec = @splat(0),
};
const Glyph = struct { uv: Vec, left: f32, top: f32 };

fn rect(bounds: ui.Rect) Vec {
    return .{ bounds.x, bounds.y, bounds.width, bounds.height };
}
fn rgba(color: ui.Color) Vec {
    return .{ color.r, color.g, color.b, color.a };
}
fn compile(kind: c.GLenum, source: [:0]const u8) !c.GLuint {
    const shader = c.glCreateShader(kind);
    if (shader == 0) return error.NoShader;
    errdefer c.glDeleteShader(shader);
    const source_ptr: [*c]const u8 = source.ptr;
    c.glShaderSource(shader, 1, &source_ptr, null);
    c.glCompileShader(shader);
    var ok: c.GLint = 0;
    c.glGetShaderiv(shader, c.GL_COMPILE_STATUS, &ok);
    if (ok == 0) {
        var buf: [1024]u8 = undefined;
        var size: c.GLsizei = 0;
        c.glGetShaderInfoLog(shader, buf.len, &size, &buf);
        std.log.err("GLES shader: {s}", .{buf[0..@intCast(size)]});
        return error.ShaderCompile;
    }
    return shader;
}
fn link() !c.GLuint {
    const vertex = try compile(c.GL_VERTEX_SHADER, @embedFile("quad.vert"));
    defer c.glDeleteShader(vertex);
    const fragment = try compile(c.GL_FRAGMENT_SHADER, @embedFile("quad.frag"));
    defer c.glDeleteShader(fragment);
    const program = c.glCreateProgram();
    errdefer c.glDeleteProgram(program);
    c.glAttachShader(program, vertex);
    c.glAttachShader(program, fragment);
    c.glLinkProgram(program);
    var ok: c.GLint = 0;
    c.glGetProgramiv(program, c.GL_LINK_STATUS, &ok);
    if (ok == 0) return error.ShaderLink;
    return program;
}

pub const Renderer = struct {
    allocator: std.mem.Allocator,
    library: c.FT_Library = null,
    face: c.FT_Face = null,
    program: c.GLuint = 0,
    vao: c.GLuint = 0,
    buffer: c.GLuint = 0,
    atlas: c.GLuint = 0,
    viewport: c.GLint = -1,
    fallback: Glyph = undefined,
    glyphs: std.AutoHashMapUnmanaged(u32, Glyph) = .empty,
    instances: std.ArrayList(Quad) = .empty,

    pub fn init(allocator: std.mem.Allocator) !Renderer {
        var self: Renderer = .{ .allocator = allocator };
        errdefer self.deinit();
        const font = @embedFile("lilex");
        if (c.FT_Init_FreeType(&self.library) != 0 or
            c.FT_New_Memory_Face(self.library, font, font.len, 0, &self.face) != 0 or
            c.FT_Set_Pixel_Sizes(self.face, 0, 14) != 0) return error.FontInit;
        self.program = try link();
        self.viewport = c.glGetUniformLocation(self.program, "viewport");
        c.glUseProgram(self.program);
        c.glUniform1i(c.glGetUniformLocation(self.program, "atlas"), 0);
        c.glGenVertexArrays(1, &self.vao);
        c.glBindVertexArray(self.vao);
        c.glGenBuffers(1, &self.buffer);
        c.glBindBuffer(c.GL_ARRAY_BUFFER, self.buffer);
        inline for (.{ "rect", "clip", "color", "uv", "params" }, 0..) |field, i| {
            c.glEnableVertexAttribArray(i);
            c.glVertexAttribPointer(i, 4, c.GL_FLOAT, c.GL_FALSE, @sizeOf(Quad), @ptrFromInt(@offsetOf(Quad, field)));
            c.glVertexAttribDivisor(i, 1);
        }
        c.glGenTextures(1, &self.atlas);
        c.glBindTexture(c.GL_TEXTURE_2D, self.atlas);
        c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_R8, atlas_size, atlas_size, 0, c.GL_RED, c.GL_UNSIGNED_BYTE, null);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
        c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 1);
        c.glEnable(c.GL_BLEND);
        c.glBlendFunc(c.GL_ONE, c.GL_ONE_MINUS_SRC_ALPHA);
        // Keep a fallback available even after the bounded atlas fills.
        self.fallback = try self.glyph(0);
        if (c.glGetError() != c.GL_NO_ERROR) return error.RendererInit;
        return self;
    }

    pub fn deinit(self: *Renderer) void {
        self.instances.deinit(self.allocator);
        self.glyphs.deinit(self.allocator);
        c.glDeleteTextures(1, &self.atlas);
        c.glDeleteBuffers(1, &self.buffer);
        c.glDeleteVertexArrays(1, &self.vao);
        c.glDeleteProgram(self.program);
        if (self.face != null) _ = c.FT_Done_Face(self.face);
        if (self.library != null) _ = c.FT_Done_FreeType(self.library);
    }

    fn glyph(self: *Renderer, codepoint: u21) !Glyph {
        const index = c.FT_Get_Char_Index(self.face, codepoint);
        if (self.glyphs.get(index)) |cached| return cached;
        const slot = self.glyphs.count();
        if (slot >= per_row * per_row) return self.fallback;
        if (c.FT_Load_Glyph(self.face, index, c.FT_LOAD_RENDER) != 0) return error.GlyphRaster;
        const rendered = self.face.*.glyph.*;
        const bitmap = rendered.bitmap;
        if (bitmap.width > cell or bitmap.rows > cell or bitmap.pitch < 0 or bitmap.pixel_mode != c.FT_PIXEL_MODE_GRAY) return error.UnsupportedGlyph;
        const x = slot % per_row * cell;
        const y = slot / per_row * cell;
        if (bitmap.rows != 0 and bitmap.width != 0) {
            c.glPixelStorei(c.GL_UNPACK_ROW_LENGTH, bitmap.pitch);
            c.glTexSubImage2D(c.GL_TEXTURE_2D, 0, @intCast(x), @intCast(y), @intCast(bitmap.width), @intCast(bitmap.rows), c.GL_RED, c.GL_UNSIGNED_BYTE, bitmap.buffer);
            c.glPixelStorei(c.GL_UNPACK_ROW_LENGTH, 0);
        }
        const result: Glyph = .{
            .left = @floatFromInt(rendered.bitmap_left),
            .top = @floatFromInt(rendered.bitmap_top),
            .uv = .{ unit(x), unit(y), unit(bitmap.width), unit(bitmap.rows) },
        };
        try self.glyphs.put(self.allocator, index, result);
        return result;
    }
    fn unit(value: u32) f32 {
        return @as(f32, @floatFromInt(value)) / atlas_size;
    }

    pub fn draw(self: *Renderer, scene: ui.graphics.Scene, width: i32, height: i32) !void {
        if (width <= 0 or height <= 0) return;
        self.instances.clearRetainingCapacity();
        const bg = scene.background;
        c.glViewport(0, 0, width, height);
        c.glClearColor(bg.r, bg.g, bg.b, bg.a);
        c.glClear(c.GL_COLOR_BUFFER_BIT);
        c.glUniform2f(self.viewport, @floatFromInt(width), @floatFromInt(height));
        for (scene.items) |item| {
            if (!std.meta.eql(item.transform, ui.graphics.Transform.identity)) return error.UnsupportedTransform;
            var q: Quad = .{ .rect = rect(item.rect), .clip = rect(item.clip), .color = rgba(item.color) };
            switch (item.kind) {
                .rect => q.params[1] = item.radius,
                .line => {
                    const segment = item.segment orelse return error.NoSegment;
                    q.params = .{ 2, segment.width / 2, 0, 0 };
                    q.uv = .{ segment.start.x, segment.start.y, segment.end.x, segment.end.y };
                },
                .text => {
                    // Match the eight-pixel advance of the portable fixed metrics.
                    var it = (try std.unicode.Utf8View.init(item.text)).iterator();
                    var x = item.rect.x;
                    const baseline = @round(item.rect.y + item.rect.height / 2 + 5);
                    while (it.nextCodepoint()) |cp| : (x += 8) {
                        if (x >= item.clip.x + item.clip.width) break;
                        if (cp == ' ' or x + cell < item.clip.x) continue;
                        const g = try self.glyph(cp);
                        q.rect = .{ @round(x) + g.left, baseline - g.top, g.uv[2] * atlas_size, g.uv[3] * atlas_size };
                        q.params[0] = 1;
                        q.uv = g.uv;
                        try self.instances.append(self.allocator, q);
                    }
                    continue;
                },
                .image, .gradient => return error.UnsupportedPrimitive,
            }
            try self.instances.append(self.allocator, q);
        }
        if (self.instances.items.len > 0) {
            const data = std.mem.sliceAsBytes(self.instances.items);
            c.glBufferData(c.GL_ARRAY_BUFFER, @intCast(data.len), data.ptr, c.GL_STREAM_DRAW);
            c.glDrawArraysInstanced(c.GL_TRIANGLE_STRIP, 0, 4, @intCast(self.instances.items.len));
        }
        if (c.glGetError() != c.GL_NO_ERROR) return error.Draw;
    }
};
