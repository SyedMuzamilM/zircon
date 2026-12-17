//! UTF-16 selection offsets across the browser boundary; all storage and
//! search stay in Zircon's UTF-8 document. Each instance owns one document.

const std = @import("std");
const text = @import("zircon_text");
var document: ?text.Document = null;
var scratch: [2 * 1024 * 1024]u8 = undefined;
var match_start: usize = 0;
var match_end: usize = 0;

export fn buffer() [*]u8 {
    return &scratch;
}
export fn capacity() usize {
    return scratch.len;
}

fn input(len: usize) ?[]const u8 {
    if (len > scratch.len) return null;
    const bytes = scratch[0..len];
    if (std.mem.findScalar(u8, bytes, 0) != null) return null;
    return bytes;
}

// Build the replacement first: an invalid file or a failed allocation
// must leave the current document and its undo stack intact.
export fn openText(len: usize) bool {
    const bytes = input(len) orelse return false;
    var next = text.Document.init(std.heap.wasm_allocator, bytes) catch return false;
    next.setHistoryLimit(64);
    if (document) |*old| old.deinit();
    document = next;
    return true;
}

export fn replace(start: usize, end: usize, len: usize) bool {
    const doc = if (document) |*d| d else return false;
    const bytes = input(len) orelse return false;
    if (start > end) return false;
    var snap = doc.snapshot();
    defer snap.deinit();
    const first = snap.byteOffsetFromUtf16(start) catch return false;
    const last = snap.byteOffsetFromUtf16(end) catch return false;
    if (snap.byteLen() - (last - first) + len > capacity()) return false;
    var change = doc.apply(doc.revision(), &.{.{ .range = .{ .start = first, .end = last }, .text = bytes }}, 0) catch return false;
    change.deinit();
    return true;
}

export fn copyText() usize {
    const doc = if (document) |*d| d else return 0;
    var snap = doc.snapshot();
    defer snap.deinit();
    var chunks = snap.chunks(.{ .start = 0, .end = snap.byteLen() }) catch unreachable;
    var offset: usize = 0;
    while (chunks.next()) |part| {
        @memcpy(scratch[offset..][0..part.len], part);
        offset += part.len;
    }
    return offset;
}

export fn state() u64 {
    return if (document) |*doc| doc.stateId() else 0;
}
export fn canStep(back: bool) bool {
    return if (document) |*doc| doc.historyTarget(if (back) .undo else .redo) != null else false;
}
export fn step(back: bool) bool {
    const doc = if (document) |*d| d else return false;
    return (if (back) doc.undo() else doc.redo()) catch false;
}

// 0 = no match, 1 = direct, 2 = wrapped, -1 = rejected query / bad offset.
export fn find(len: usize, from: usize, back: bool, sensitive: bool) i32 {
    const doc = if (document) |*d| d else return -1;
    const query = input(len) orelse return -1;
    if (len == 0) return 0;
    var snap = doc.snapshot();
    defer snap.deinit();
    const origin = snap.byteOffsetFromUtf16(from) catch return -1;
    const direction: text.Direction = if (back) .backward else .forward;
    const first = snap.find(query, origin, direction, sensitive) catch return -1;
    const hit = first orelse (snap.find(query, if (back) snap.byteLen() else 0, direction, sensitive) catch return -1) orelse return 0;
    match_start = snap.utf16Offset(hit.start) catch return -1;
    match_end = snap.utf16Offset(hit.end) catch return -1;
    return if (first != null) 1 else 2;
}
export fn matchStart() usize {
    return match_start;
}
export fn matchEnd() usize {
    return match_end;
}

// The browser reports selections in UTF-16 units, including astral characters.
var column: usize = 1;
export fn lineAt(units: usize) usize {
    const doc = if (document) |*d| d else return 0;
    var snap = doc.snapshot();
    defer snap.deinit();
    const offset = snap.byteOffsetFromUtf16(units) catch return 0;
    const point = snap.pointAt(offset) catch return 0;
    const start = snap.utf16Offset(offset - point.byte_column) catch return 0;
    column = units - start + 1;
    return point.line + 1;
}
export fn columnAtLastLine() usize {
    return column;
}
