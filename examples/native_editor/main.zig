//! A native Linux editor prototype. The window/event adapter is SDL2; the
//! editor, layout, scene, batching, glyph cache and shaders are Zircon's.
const std = @import("std");
const c = @import("platform");
const editor = @import("zircon_editor");
const text = @import("zircon_text");
const ui = @import("zircon_ui");
const workspace = @import("zircon_workspace");
const renderer_module = @import("renderer.zig");
const session_module = @import("session.zig");
const Renderer = renderer_module.Renderer;
const Session = session_module.Session;

const sample =
    \\// Zircon  /  Linux native rendering prototype
    \\// Scratch buffer only. Copy edits before closing.
    \\
    \\const std = @import("std");
    \\
    \\pub fn main() void {
    \\    std.debug.print("Hello from Zircon!", .{});
    \\}
;
const width = 832;
const height = 480;
const caret = ui.Color.rgb(0x65e5ac);
const selection = ui.Color.rgb(0x334e88);
const View = struct {
    document: *text.Document,
    state: editor.Editor,

    pub fn render(self: *const View, b: *ui.Ui) !ui.Element {
        return b.fluent().adopt(try self.state.render(self.document, b)).listeners(.{ .focusable = true, .on_input = b.onInput(input) }).build();
    }
    fn input(self: *View, e: *ui.Event(ui.Input), cx: *ui.Context(View)) !void {
        var result = try self.state.handle(self.document, e);
        defer if (result.change) |*change| change.deinit();
        if (result.handled) cx.notify();
    }
    pub fn deinit(self: *View, _: std.mem.Allocator) void {
        self.state.deinit();
    }
    fn matches(self: *const View, expected: []const u8) !bool {
        var snapshot = self.document.snapshot();
        defer snapshot.deinit();
        if (snapshot.byteLen() != expected.len) return false;
        var it = try snapshot.chunks(.{ .start = 0, .end = expected.len });
        var offset: usize = 0;
        while (it.next()) |part| {
            if (!std.mem.eql(u8, part, expected[offset..][0..part.len])) return false;
            offset += part.len;
        }
        return offset == expected.len;
    }
};
fn open(app: *ui.App, allocator: std.mem.Allocator, session: Session, verify: bool) !ui.WindowHandle {
    var state = try editor.Editor.init(allocator);
    errdefer state.deinit();
    if (session.record.path == null or std.mem.endsWith(u8, session.record.title(), ".zig")) state.language = .zig;
    state.theme.selection = selection;
    state.cursor_config.color = caret;
    state.cursor_config.blink = !verify;
    const doc = &session.record.doc;
    var snapshot = doc.snapshot();
    defer snapshot.deinit();
    state.synchronize(snapshot);
    return app.openWindow(View, .{ .visible = false, .width = width, .height = height, .background = state.theme.background }, .{ .document = doc, .state = state });
}

fn key(sym: c.SDL_Keycode) ui.Key {
    return switch (sym) {
        c.SDLK_LEFT => .left,
        c.SDLK_RIGHT => .right,
        c.SDLK_UP => .up,
        c.SDLK_DOWN => .down,
        c.SDLK_BACKSPACE => .backspace,
        c.SDLK_DELETE => .delete,
        c.SDLK_RETURN, c.SDLK_KP_ENTER => .enter,
        c.SDLK_TAB => .tab,
        c.SDLK_ESCAPE => .escape,
        c.SDLK_HOME => .home,
        c.SDLK_END => .end,
        c.SDLK_PAGEUP => .page_up,
        c.SDLK_PAGEDOWN => .page_down,
        c.SDLK_a => .a,
        c.SDLK_c => .c,
        c.SDLK_v => .v,
        c.SDLK_x => .x,
        c.SDLK_y => .y,
        c.SDLK_z => .z,
        else => .unknown,
    };
}

fn dispatch(app: *ui.App, h: ui.WindowHandle, event: c.SDL_Event) !void {
    switch (event.type) {
        c.SDL_TEXTINPUT => try app.dispatch(h, .{ .text = std.mem.sliceTo(&event.text.text, 0) }),
        c.SDL_KEYDOWN => {
            const code = key(event.key.keysym.sym);
            if (code == .unknown) return;
            const mod = event.key.keysym.mod;
            const ctrl = mod & c.KMOD_CTRL != 0;
            const surface = (try app.window(h)).surface.?;
            if (ctrl and code == .v) {
                const value = c.SDL_GetClipboardText() orelse return error.ReadClipboard;
                defer c.SDL_free(value);
                const bytes = std.mem.span(value);
                if (bytes.len == 0 or !std.unicode.utf8ValidateSlice(bytes)) return;
                try surface.ops.clipboard_write(surface.context, bytes);
            }
            try app.dispatch(h, .{ .key_down = .{ .key = code, .repeat = event.key.repeat != 0, .modifiers = .{ .command = ctrl, .shift = mod & c.KMOD_SHIFT != 0, .alt = mod & c.KMOD_ALT != 0 } } });
            if (ctrl and (code == .c or code == .x)) {
                const a = std.heap.page_allocator;
                const bytes = try surface.ops.clipboard_read(surface.context, a);
                defer a.free(bytes);
                const owned = try a.dupeSentinel(u8, bytes, 0);
                defer a.free(owned);
                if (c.SDL_SetClipboardText(owned.ptr) != 0) std.log.warn("Clipboard unavailable", .{});
            }
        },
        c.SDL_MOUSEBUTTONDOWN, c.SDL_MOUSEBUTTONUP => {
            if (event.button.button != c.SDL_BUTTON_LEFT) return;
            const pos = ui.Point{ .x = @floatFromInt(event.button.x), .y = @floatFromInt(event.button.y) };
            try app.dispatch(h, if (event.type == c.SDL_MOUSEBUTTONDOWN)
                .{ .pointer_down = .{ .position = pos, .clicks = event.button.clicks, .modifiers = .{ .shift = c.SDL_GetModState() & c.KMOD_SHIFT != 0 } } }
            else
                .{ .pointer_up = .{ .position = pos } });
        },
        c.SDL_MOUSEMOTION => try app.dispatch(h, .{ .pointer_move = .{ .position = .{ .x = @floatFromInt(event.motion.x), .y = @floatFromInt(event.motion.y) } } }),
        c.SDL_MOUSEWHEEL => {
            var x: c_int = 0;
            var y: c_int = 0;
            _ = c.SDL_GetMouseState(&x, &y);
            const scale: f32 = if (event.wheel.direction == c.SDL_MOUSEWHEEL_FLIPPED) -44 else 44;
            try app.dispatch(h, .{ .scroll = .{ .position = .{ .x = @floatFromInt(x), .y = @floatFromInt(y) }, .x = -@as(f32, @floatFromInt(event.wheel.x)) * scale, .y = @as(f32, @floatFromInt(event.wheel.y)) * scale } });
        },
        c.SDL_WINDOWEVENT => switch (event.window.event) {
            c.SDL_WINDOWEVENT_SIZE_CHANGED => try app.dispatch(h, .{ .resize = .{ .width = @floatFromInt(event.window.data1), .height = @floatFromInt(event.window.data2) } }),
            c.SDL_WINDOWEVENT_FOCUS_GAINED, c.SDL_WINDOWEVENT_FOCUS_LOST => try app.dispatch(h, .{ .focus = event.window.event == c.SDL_WINDOWEVENT_FOCUS_GAINED }),
            else => {},
        },
        else => {},
    }
}

fn pixelCount(data: []const [4]u8, color: ui.Color) usize {
    const rgb = [3]u8{ @intFromFloat(@round(color.r * 255)), @intFromFloat(@round(color.g * 255)), @intFromFloat(@round(color.b * 255)) };
    var count: usize = 0;
    for (data) |pixel| {
        // Allow a small amount of per-channel driver dithering.
        for (pixel[0..3], rgb) |component, target| {
            if (@abs(@as(i16, component) - target) > 2) break;
        } else count += 1;
    }
    return count;
}

fn readFrame(app: *ui.App, h: ui.WindowHandle, renderer: *Renderer, pixels: [][4]u8, at: f64) !u64 {
    _ = try app.step(at);
    try renderer.draw((try app.window(h)).frames.committed.scene, width, height);
    c.glReadPixels(0, 0, width, height, c.GL_RGBA, c.GL_UNSIGNED_BYTE, pixels.ptr);
    if (c.glGetError() != c.GL_NO_ERROR) return error.Readback;
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(pixels));
}
fn verifyEditor(app: *ui.App, h: ui.WindowHandle, renderer: *Renderer, allocator: std.mem.Allocator) !void {
    const pixels = try allocator.alloc([4]u8, width * height);
    defer allocator.free(pixels);
    const entity = try app.windowEntity(View, h);
    const first = try readFrame(app, h, renderer, pixels, 0);
    const theme: editor.Theme = .{};
    if (pixelCount(pixels, caret) == 0 or renderer.glyphs.count() < 10 or pixelCount(pixels, theme.tokens[1]) == 0) return error.MissingCaretOrGlyphs;
    try dispatch(app, h, .{ .key = .{ .type = c.SDL_KEYDOWN, .keysym = .{ .sym = c.SDLK_a, .mod = c.KMOD_LCTRL } } });
    const selected = try readFrame(app, h, renderer, pixels, 0.1);
    if (selected == first or pixelCount(pixels, selection) < 50) return error.NoSelection;
    var input: c.SDL_TextInputEvent = .{ .type = c.SDL_TEXTINPUT };
    const replacement = "const answer = 42;";
    @memcpy(input.text[0..replacement.len], replacement);
    try dispatch(app, h, .{ .text = input });
    const edited = try readFrame(app, h, renderer, pixels, 0.2);
    if (edited == first or edited == selected or !try app.read(entity, View.matches, .{replacement}) or pixelCount(pixels, caret) == 0) return error.EditNotRendered;
    try dispatch(app, h, .{ .key = .{ .type = c.SDL_KEYDOWN, .keysym = .{ .sym = c.SDLK_z, .mod = c.KMOD_LCTRL } } });
    _ = try readFrame(app, h, renderer, pixels, 0.3);
    if (!try app.read(entity, View.matches, .{sample})) return error.UndoFailed;
    std.debug.print("initial={x} selected={x} edited={x} glyphs={d} undo=ok\n", .{ first, selected, edited, renderer.glyphs.count() });
}

fn platformError() error{Platform} {
    std.log.err("SDL: {s}", .{c.SDL_GetError()});
    return error.Platform;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const verify = args.len == 2 and std.mem.eql(u8, args[1], "--verify");
    if (args.len > 2) return error.ExpectedOneExistingTextFile;
    var files = try workspace.Workspace.init(init.gpa, init.io, ".");
    defer files.deinit();
    const id = if (args.len == 2 and !verify) try files.open(args[1]) else try files.untitled(sample);
    var session = try Session.init(&files, id);
    if (c.SDL_Init(c.SDL_INIT_VIDEO) != 0) return platformError();
    defer c.SDL_Quit();
    if (c.SDL_GL_SetAttribute(c.SDL_GL_CONTEXT_PROFILE_MASK, c.SDL_GL_CONTEXT_PROFILE_ES) != 0 or
        c.SDL_GL_SetAttribute(c.SDL_GL_CONTEXT_MAJOR_VERSION, 3) != 0 or
        c.SDL_GL_SetAttribute(c.SDL_GL_CONTEXT_MINOR_VERSION, 0) != 0) return platformError();
    const flags: u32 = c.SDL_WINDOW_OPENGL | c.SDL_WINDOW_RESIZABLE;
    const win = c.SDL_CreateWindow("Zircon | Linux prototype", c.SDL_WINDOWPOS_CENTERED, c.SDL_WINDOWPOS_CENTERED, width, height, if (verify) flags | c.SDL_WINDOW_HIDDEN else flags) orelse return platformError();
    defer c.SDL_DestroyWindow(win);
    c.SDL_SetWindowMinimumSize(win, 620, 160);
    const context = c.SDL_GL_CreateContext(win) orelse return platformError();
    defer c.SDL_GL_DeleteContext(context);
    std.debug.print("driver={s} renderer={s} version={s}\n", .{ c.SDL_GetCurrentVideoDriver(), c.glGetString(c.GL_RENDERER), c.glGetString(c.GL_VERSION) });
    var renderer = try Renderer.init(init.gpa);
    defer renderer.deinit();
    var app = try ui.App.init(.{ .allocator = init.gpa });
    defer app.deinit();
    const h = try open(&app, init.gpa, session, verify);
    if (verify) return verifyEditor(&app, h, &renderer, init.gpa);

    c.SDL_StartTextInput();
    defer c.SDL_StopTextInput();
    var expose = true;
    while (true) {
        const now = @as(f64, @floatFromInt(c.SDL_GetTicks64())) / 1000;
        if (try app.step(now) > 0 or expose) {
            var w: c_int = 0;
            var height_px: c_int = 0;
            c.SDL_GL_GetDrawableSize(win, &w, &height_px);
            try session.draw(win, &renderer, (try app.window(h)).frames.committed.scene, w, height_px);
            c.SDL_GL_SwapWindow(win);
            expose = false;
        }
        var event: c.SDL_Event = undefined;
        // Wake on input or the next requested animation, not at 60 Hz while idle.
        const window = try app.window(h);
        const until = window.deadline orelse (now + 0.5);
        const wait_ms: c_int = if (window.scene_animating) 16 else @intFromFloat(@ceil(std.math.clamp((until - now) * 1000, 1, 500)));
        if (c.SDL_WaitEventTimeout(&event, wait_ms) == 0) continue;
        while (true) {
            if (event.type == c.SDL_WINDOWEVENT and event.window.event == c.SDL_WINDOWEVENT_EXPOSED) expose = true;
            switch (session.route(event)) {
                .quit => return,
                .redraw => expose = true,
                .ignore => {},
                .editor => try dispatch(&app, h, event),
            }
            if (c.SDL_PollEvent(&event) == 0) break;
        }
    }
}

test {
    _ = session_module;
}
