const std = @import("std");

pub fn humanSize(bytes: i64, buf: []u8) []const u8 {
    if (bytes <= 0) {
        return std.fmt.bufPrint(buf, "0 B", .{}) catch "0 B";
    }
    const u: u64 = @intCast(bytes);
    const unit: u64 = 1024;
    if (u < unit) {
        return std.fmt.bufPrint(buf, "{d} B", .{u}) catch "?";
    }
    const suffixes = "KMGTPE";
    var div: u64 = unit;
    var exp: usize = 0;
    var n: u64 = u / unit;
    while (n >= unit and exp + 1 < suffixes.len) : (n /= unit) {
        div *= unit;
        exp += 1;
    }
    const whole = u / div;
    const rem = (u % div) * 10 / div;
    return std.fmt.bufPrint(buf, "{d}.{d} {c}iB", .{ whole, rem, suffixes[exp] }) catch "?";
}

pub fn fmtDate(epoch_secs: i64, buf: []u8) []const u8 {
    if (epoch_secs <= 0) return "?";
    const secs: u64 = @intCast(epoch_secs);
    const es = std.time.epoch.EpochSeconds{ .secs = secs };
    const ed = es.getEpochDay();
    const yd = ed.calculateYearDay();
    const md = yd.calculateMonthDay();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{
        yd.year,
        md.month.numeric(),
        md.day_index + 1,
    }) catch "?";
}

pub fn relDate(epoch_secs: i64, now_secs: i64, buf: []u8) []const u8 {
    if (epoch_secs <= 0) return "?";
    const diff: i64 = if (now_secs > epoch_secs) now_secs - epoch_secs else 0;
    const days: i64 = @divFloor(diff, 86400);
    if (days <= 0) return "today";
    if (days == 1) return "1d ago";
    if (days < 14) return std.fmt.bufPrint(buf, "{d}d ago", .{days}) catch "?";
    if (days < 60) return std.fmt.bufPrint(buf, "{d}w ago", .{@divFloor(days, 7)}) catch "?";
    if (days < 365) return std.fmt.bufPrint(buf, "{d}mo ago", .{@divFloor(days, 30)}) catch "?";
    return std.fmt.bufPrint(buf, "{d}y ago", .{@divFloor(days, 365)}) catch "?";
}

test "humanSize formats bytes, KiB, MiB, GiB" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("0 B", humanSize(0, &buf));
    try std.testing.expectEqualStrings("512 B", humanSize(512, &buf));
    try std.testing.expectEqualStrings("1.5 KiB", humanSize(1536, &buf));
    try std.testing.expectEqualStrings("2.0 MiB", humanSize(2 * 1024 * 1024, &buf));
}

test "fmtDate formats UTC YYYY-MM-DD" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("?", fmtDate(0, &buf));
    // 2024-01-01T00:00:00Z = 1704067200
    try std.testing.expectEqualStrings("2024-01-01", fmtDate(1704067200, &buf));
}

test "relDate formats relative durations" {
    var buf: [32]u8 = undefined;
    const now: i64 = 1_700_000_000;
    try std.testing.expectEqualStrings("?", relDate(0, now, &buf));
    try std.testing.expectEqualStrings("today", relDate(now - 3600, now, &buf));
    try std.testing.expectEqualStrings("1d ago", relDate(now - 86400, now, &buf));
    try std.testing.expectEqualStrings("5d ago", relDate(now - 5 * 86400, now, &buf));
    try std.testing.expectEqualStrings("3w ago", relDate(now - 21 * 86400, now, &buf));
    try std.testing.expectEqualStrings("2mo ago", relDate(now - 65 * 86400, now, &buf));
    try std.testing.expectEqualStrings("2y ago", relDate(now - 730 * 86400, now, &buf));
}
