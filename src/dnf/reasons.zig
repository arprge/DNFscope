const std = @import("std");
const Allocator = std.mem.Allocator;

pub const libdnf_dir = "/usr/lib/sysimage/libdnf5";

pub fn isUserReason(reason: []const u8) bool {
    return std.mem.eql(u8, reason, "User") or std.mem.eql(u8, reason, "External User");
}

pub const ReasonMap = struct {
    map: std.StringHashMapUnmanaged([]const u8) = .{},

    pub fn get(self: ReasonMap, key: []const u8) ?[]const u8 {
        return self.map.get(key);
    }

    pub fn deinit(self: *ReasonMap, alloc: Allocator) void {
        var it = self.map.iterator();
        while (it.next()) |entry| {
            alloc.free(entry.key_ptr.*);
            alloc.free(entry.value_ptr.*);
        }
        self.map.deinit(alloc);
    }
};

/// Reads the per-package install reason written by libdnf5 (`packages.toml`).
pub fn loadReasons(alloc: Allocator, io: std.Io) !ReasonMap {
    const path = try std.fs.path.join(alloc, &.{ libdnf_dir, "packages.toml" });
    defer alloc.free(path);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(32 * 1024 * 1024));
    defer alloc.free(bytes);
    return parseReasons(alloc, bytes);
}

fn parseQuoted(slice: []const u8) ?struct { val: []const u8, rest: []const u8 } {
    if (slice.len < 2 or slice[0] != '"') return null;
    var i: usize = 1;
    while (i < slice.len) : (i += 1) {
        if (slice[i] == '\\') return null; // unsupported escape
        if (slice[i] == '"') {
            if (i == 1) return null; // empty key/value unsupported
            return .{ .val = slice[1..i], .rest = slice[i + 1 ..] };
        }
    }
    return null;
}

/// Parses `"name.arch" = {reason = "User"}` records under `[packages]`.
pub fn parseReasons(alloc: Allocator, content: []const u8) !ReasonMap {
    var out = ReasonMap{};
    errdefer out.deinit(alloc);

    var in_packages = false;
    var found_packages = false;
    var lines = std.mem.splitScalar(u8, content, '\n');

    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;

        if (line[0] == '[') {
            const no_comment = if (std.mem.indexOfScalar(u8, line, '#')) |idx|
                std.mem.trim(u8, line[0..idx], " \t")
            else
                line;
            in_packages = std.mem.eql(u8, no_comment, "[packages]");
            found_packages = found_packages or in_packages;
            continue;
        }
        if (!in_packages) continue;

        const key_part = parseQuoted(line) orelse return error.UnsupportedReasonRecord;
        var rest = std.mem.trimStart(u8, key_part.rest, " \t");
        if (rest.len == 0 or rest[0] != '=') return error.UnsupportedReasonRecord;
        rest = std.mem.trimStart(u8, rest[1..], " \t");
        if (rest.len == 0 or rest[0] != '{') return error.UnsupportedReasonRecord;
        rest = std.mem.trimStart(u8, rest[1..], " \t");
        if (!std.mem.startsWith(u8, rest, "reason")) return error.UnsupportedReasonRecord;
        rest = std.mem.trimStart(u8, rest["reason".len..], " \t");
        if (rest.len == 0 or rest[0] != '=') return error.UnsupportedReasonRecord;
        rest = std.mem.trimStart(u8, rest[1..], " \t");

        const val_part = parseQuoted(rest) orelse return error.UnsupportedReasonRecord;
        rest = std.mem.trimStart(u8, val_part.rest, " \t");
        if (rest.len > 0 and rest[0] == ',') {
            rest = std.mem.trimStart(u8, rest[1..], " \t");
        }
        if (rest.len == 0 or rest[0] != '}') return error.UnsupportedReasonRecord;
        rest = std.mem.trimStart(u8, rest[1..], " \t");
        if (rest.len > 0 and rest[0] != '#') return error.UnsupportedReasonRecord;

        if (out.map.contains(key_part.val)) return error.DuplicatePackageReason;

        const k = try alloc.dupe(u8, key_part.val);
        errdefer alloc.free(k);
        const v = try alloc.dupe(u8, val_part.val);
        errdefer alloc.free(v);
        try out.map.put(alloc, k, v);
    }

    if (!found_packages) return error.MissingPackagesTable;
    return out;
}

test "parseReasons valid and error cases" {
    const alloc = std.testing.allocator;
    const valid =
        \\version = "1.0"
        \\[packages]
        \\"ripgrep.x86_64" = { reason = "User" }
        \\"glibc.x86_64" = { reason = "Dependency", } # comment
        \\
    ;
    var rm = try parseReasons(alloc, valid);
    defer rm.deinit(alloc);

    try std.testing.expectEqualStrings("User", rm.get("ripgrep.x86_64").?);
    try std.testing.expectEqualStrings("Dependency", rm.get("glibc.x86_64").?);
    try std.testing.expect(isUserReason("User"));
    try std.testing.expect(isUserReason("External User"));
    try std.testing.expect(!isUserReason("Dependency"));

    try std.testing.expectError(error.MissingPackagesTable, parseReasons(alloc, "version = \"1.0\"\n"));
    try std.testing.expectError(error.DuplicatePackageReason, parseReasons(alloc,
        \\[packages]
        \\"a.x86_64" = { reason = "User" }
        \\"a.x86_64" = { reason = "User" }
        \\
    ));
}
