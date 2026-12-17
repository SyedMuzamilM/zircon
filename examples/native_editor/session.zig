//! One existing file or an unnamed scratch document, using the same disk
//! stamps and atomic publication policy as Zircon's workspace.
const std = @import("std");
const c = @import("platform");
const ui = @import("zircon_ui");
const workspace = @import("zircon_workspace");
const renderer_module = @import("renderer.zig");
const Renderer = renderer_module.Renderer;

const Action = enum { editor, ignore, redraw, quit };
const Status = enum { editing, closing, conflict, failed, unnamed };

pub const Session = struct {
    files: *workspace.Workspace,
    id: workspace.DocumentId,
    record: *workspace.Record,
    initial: u64,
    status: Status = .editing,
    title_dirty: ?bool = null,
    title_status: ?Status = null,

    pub fn init(files: *workspace.Workspace, id: workspace.DocumentId) !Session {
        const record = try files.get(id);
        return .{ .files = files, .id = id, .record = record, .initial = record.doc.stateId() };
    }

    fn dirty(self: Session) bool {
        return if (self.record.path == null) self.record.doc.stateId() != self.initial else self.record.dirty();
    }

    fn save(self: *Session) Action {
        const closing = self.status == .closing;
        if (self.record.path == null) {
            self.status = .unnamed;
            return .redraw;
        }
        if (self.dirty()) {
            self.files.save(self.id, null) catch |err| {
                self.status = switch (err) {
                    error.DiskConflict, error.DiskChanged => .conflict,
                    else => .failed,
                };
                return .redraw;
            };
        }
        self.status = .editing;
        return if (closing) .quit else .redraw;
    }

    pub fn route(self: *Session, event: c.SDL_Event) Action {
        const ctrl = event.type == c.SDL_KEYDOWN and event.key.keysym.mod & c.KMOD_CTRL != 0;
        const quit = ctrl and event.key.keysym.sym == c.SDLK_q;
        if (ctrl and (quit or event.key.keysym.sym == c.SDLK_s) and event.key.repeat != 0) return .ignore;
        if (self.status == .closing and quit and event.key.keysym.mod & c.KMOD_SHIFT != 0) return .quit;
        if (event.type == c.SDL_QUIT or quit) {
            if (!self.dirty()) return .quit;
            self.status = .closing;
            return .redraw;
        }
        if (ctrl and event.key.keysym.sym == c.SDLK_s) return self.save();
        if (event.type == c.SDL_KEYDOWN and event.key.keysym.sym == c.SDLK_ESCAPE and self.status != .editing) {
            self.status = .editing;
            return .redraw;
        }
        if (self.status == .closing and event.type != c.SDL_WINDOWEVENT) return .ignore;
        return .editor;
    }

    fn title(self: *Session, window: *c.SDL_Window) !void {
        const changed = self.dirty();
        if (self.title_dirty == changed and self.title_status == self.status) return;
        const suffix: []const u8 = switch (self.status) {
            .closing => "Confirm close",
            .conflict => "Disk conflict",
            .failed => "Save failed",
            .unnamed => "No save path",
            .editing => if (self.record.path == null) "Scratch" else if (changed) "Modified" else "Saved",
        };
        const name = if (self.record.path == null) "Untitled" else self.record.title();
        const label = try std.fmt.allocPrintSentinel(self.files.allocator, "Zircon | Linux prototype | {s}{s} | {s}", .{ if (changed) "* " else "", name, suffix }, 0);
        defer self.files.allocator.free(label);
        c.SDL_SetWindowTitle(window, label.ptr);
        self.title_status = self.status;
        self.title_dirty = changed;
    }

    pub fn draw(self: *Session, window: *c.SDL_Window, renderer: *Renderer, scene: ui.graphics.Scene, width: i32, height: i32) !void {
        try self.title(window);
        if (self.status == .editing or width <= 0 or height <= 0) return renderer.draw(scene, width, height);
        const message: []const u8 = switch (self.status) {
            .editing => unreachable,
            .closing => if (self.record.path != null)
                "Unsaved | Ctrl+S save and exit | Esc cancel | Ctrl+Shift+Q discard"
            else
                "Unsaved scratch | Esc keep editing | Ctrl+Shift+Q discard",
            .conflict => "File changed on disk. Save blocked. Copy your edits. Esc hides.",
            .failed => "Save failed. Edits remain in memory. Esc hides this message.",
            .unnamed => "Scratch only. Launch with a file path to enable saves. Esc hides.",
        };
        var arena = std.heap.ArenaAllocator.init(self.files.allocator);
        defer arena.deinit();
        const viewport = ui.Rect{ .width = @floatFromInt(width), .height = @floatFromInt(height) };
        var painter = try ui.graphics.Painter.init(arena.allocator(), viewport);
        try painter.items.appendSlice(painter.allocator, scene.items);
        const y = viewport.height - 32;
        try painter.fillRect(.{ .bounds = .{ .y = y, .width = viewport.width, .height = 32 }, .color = ui.Color.rgb(0x583c28) });
        try painter.drawText(.{ .bounds = .{ .x = 8, .y = y, .width = viewport.width - 8, .height = 32 }, .text = message, .style = .{ .mono = true, .color = ui.Color.rgb(0xffecd9) } });
        try renderer.draw(try painter.finish(scene.background), width, height);
    }
};

test "native close requires consent and a conflicting save keeps the buffer open" {
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "test.txt", .data = "one" });
    var path: [4096]u8 = undefined;
    const len = try tmp.dir.realPath(t.io, &path);
    var files = try workspace.Workspace.init(t.allocator, t.io, path[0..len]);
    defer files.deinit();
    const id = try files.open("test.txt");
    var session = try Session.init(&files, id);
    const doc = &session.record.doc;

    const save: c.SDL_Event = .{ .key = .{ .type = c.SDL_KEYDOWN, .keysym = .{ .sym = c.SDLK_s, .mod = c.KMOD_LCTRL } } };
    const close: c.SDL_Event = .{ .type = c.SDL_QUIT };
    const cancel: c.SDL_Event = .{ .key = .{ .type = c.SDL_KEYDOWN, .keysym = .{ .sym = c.SDLK_ESCAPE } } };
    const discard: c.SDL_Event = .{ .key = .{ .type = c.SDL_KEYDOWN, .keysym = .{ .sym = c.SDLK_q, .mod = c.KMOD_LCTRL | c.KMOD_LSHIFT } } };

    var first = try doc.apply(doc.revision(), &.{.{ .range = .{ .start = 0, .end = 3 }, .text = "two" }}, 0);
    first.deinit();
    try t.expectEqual(Action.redraw, session.route(discard)); // no discard without a prompt
    try t.expectEqual(Action.ignore, session.route(.{ .type = c.SDL_TEXTINPUT }));
    try t.expectEqual(Action.redraw, session.route(cancel));
    try t.expect(session.dirty());
    try t.expectEqual(Action.redraw, session.route(save));
    try t.expect(!session.dirty());
    const saved = try tmp.dir.readFileAlloc(t.io, "test.txt", t.allocator, .limited(64));
    defer t.allocator.free(saved);
    try t.expectEqualStrings("two", saved);

    var second = try doc.apply(doc.revision(), &.{.{ .range = .{ .start = 0, .end = 3 }, .text = "mine" }}, 0);
    second.deinit();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "test.txt", .data = "new" });
    try t.expectEqual(Action.redraw, session.route(close));
    try t.expectEqual(Action.redraw, session.route(save)); // must not close on failure
    try t.expectEqual(Status.conflict, session.status);
    try t.expect(session.dirty());
    var snap = doc.snapshot();
    defer snap.deinit();
    const local = try snap.copy(t.allocator, .{ .start = 0, .end = snap.byteLen() });
    defer t.allocator.free(local);
    try t.expectEqualStrings("mine", local);
    try t.expectEqual(Action.redraw, session.route(close));
    try t.expectEqual(Action.quit, session.route(discard));
    const external = try tmp.dir.readFileAlloc(t.io, "test.txt", t.allocator, .limited(64));
    defer t.allocator.free(external);
    try t.expectEqualStrings("new", external);
}
