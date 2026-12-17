//! Streaming KMP literal search, including matches crossing rope leaf edges.
//! Case-insensitive matching explicitly uses ASCII folding, not Unicode folding.
const std = @import("std");
const types = @import("types.zig");
fn fold(byte: u8, sensitive: bool) u8 {
    return if (sensitive) byte else std.ascii.toLower(byte);
}
pub fn find(snapshot: anytype, needle: []const u8, from: usize, direction: types.Direction, sensitive: bool) !?types.Range {
    if (!snapshot.isBoundary(from)) return error.InvalidOffset;
    if (!std.unicode.utf8ValidateSlice(needle)) return error.InvalidUtf8;
    if (needle.len == 0) return null;
    return switch (direction) {
        .forward => findOrdered(snapshot, needle, from, sensitive, false),
        .backward => findOrdered(snapshot, needle, from, sensitive, true),
    };
}

// Reversing both byte streams preserves exact UTF-8 matches. Build the failure
// table in that same order so overlapping matches need no second pass.
fn byteAt(bytes: []const u8, i: usize, sensitive: bool, comptime reverse: bool) u8 {
    return fold(bytes[if (reverse) bytes.len - 1 - i else i], sensitive);
}

fn findOrdered(snapshot: anytype, needle: []const u8, from: usize, sensitive: bool, comptime reverse: bool) !?types.Range {
    const start = if (reverse) 0 else from;
    const end = if (reverse) from else snapshot.byteLen();
    if (needle.len > end - start) return null;
    var local: [256]usize = undefined;
    const table = if (needle.len <= local.len) local[0..needle.len] else try std.heap.page_allocator.alloc(usize, needle.len);
    defer if (needle.len > local.len) std.heap.page_allocator.free(table);
    table[0] = 0;
    var matched: usize = 0;
    for (1..needle.len) |i| {
        const byte = byteAt(needle, i, sensitive, reverse);
        while (matched > 0 and byte != byteAt(needle, matched, sensitive, reverse)) matched = table[matched - 1];
        if (byte == byteAt(needle, matched, sensitive, reverse)) matched += 1;
        table[i] = matched;
    }
    var iterator = try snapshot.chunks(.{ .start = start, .end = end });
    iterator.reverse = reverse;
    var absolute = from;
    matched = 0;
    while (iterator.next()) |part| {
        // A leaf without the first byte in search order cannot start a
        // match. Never skip a leaf while matching across a chunk boundary.
        if (reverse and sensitive and matched == 0 and std.mem.findScalar(u8, part, needle[needle.len - 1]) == null) {
            absolute -= part.len;
            continue;
        }
        for (0..part.len) |i| {
            const byte = byteAt(part, i, sensitive, reverse);
            while (matched > 0 and byte != byteAt(needle, matched, sensitive, reverse)) matched = table[matched - 1];
            if (byte == byteAt(needle, matched, sensitive, reverse)) matched += 1;
            if (matched == needle.len) {
                const pos = if (reverse) absolute - (i + 1) else absolute + (i + 1) - needle.len;
                return .{ .start = pos, .end = pos + needle.len };
            }
        }
        if (reverse) absolute -= part.len else absolute += part.len;
    }
    return null;
}
