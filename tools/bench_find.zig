//! Measure the same public Snapshot.find entry point used for uncached Find Previous.
//! The input, validation and console writes are outside the timed sections.

const std = @import("std");
const text = @import("zircon_text");
pub fn main(init: std.process.Init) !void {
    const bytes = try init.gpa.alloc(u8, 4 * 1024 * 1024);
    defer init.gpa.free(bytes);
    @memset(bytes, 'x');
    const marker = "target";
    const last = bytes.len - 64;
    @memcpy(bytes[0..marker.len], marker);
    @memcpy(bytes[last..][0..marker.len], marker);
    var doc = try text.Document.init(init.gpa, bytes);
    defer doc.deinit();
    var snap = doc.snapshot();
    defer snap.deinit();
    for ([_]struct { name: []const u8, query: []const u8, want: ?usize }{
        .{ .name = "near", .query = marker, .want = last },
        .{ .name = "absent", .query = "absent", .want = null },
    }) |case| {
        var samples: [41]i96 = undefined;
        for (0..samples.len + 3) |i| {
            const start = std.Io.Clock.awake.now(init.io);
            const hit = try snap.find(case.query, bytes.len - i, .backward, true);
            const duration = start.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds;
            if (case.want) |pos| {
                if (hit == null or hit.?.start != pos or hit.?.end != pos + case.query.len) return error.WrongRange;
            } else if (hit != null) return error.UnexpectedMatch;
            if (i >= 3) samples[i - 3] = duration;
        }
        std.mem.sort(i96, &samples, {}, std.sort.asc(i96));
        std.debug.print("find_previous_{s} bytes={d} n={d} median_ns={d} p95_ns={d}\n", .{ case.name, bytes.len, samples.len, samples[20], samples[38] });
    }
}
