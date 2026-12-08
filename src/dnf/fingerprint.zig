const std = @import("std");
const Allocator = std.mem.Allocator;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const libdnf_dir = "/usr/lib/sysimage/libdnf5";

/// Computes a SHA-256 hex digest of libdnf5 state and the rpmdb (plus SQLite WALs)
/// so cache invalidation catches direct rpm transactions too.
pub fn fingerprint(alloc: Allocator, io: std.Io) ![]u8 {
    const res = try std.process.run(alloc, io, .{
        .argv = &.{ "rpm", "--eval", "%{_dbpath}" },
    });
    defer alloc.free(res.stdout);
    defer alloc.free(res.stderr);

    if (res.term != .exited or res.term.exited != 0) {
        return error.RpmEvalFailed;
    }
    const db_dir = std.mem.trim(u8, res.stdout, " \t\r\n");
    if (!std.fs.path.isAbsolute(db_dir)) {
        return error.InvalidDbPath;
    }
    return fingerprintDirs(alloc, io, libdnf_dir, db_dir);
}

fn hashFmt(h: *Sha256, comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch {
        // Fallback for very long paths
        const fixed = std.heap.page_allocator.alloc(u8, 4096) catch return;
        defer std.heap.page_allocator.free(fixed);
        const s2 = std.fmt.bufPrint(fixed, fmt, args) catch return;
        h.update(s2);
        return;
    };
    h.update(s);
}

pub fn fingerprintDirs(alloc: Allocator, io: std.Io, state_dir: []const u8, db_dir: []const u8) ![]u8 {
    var h = Sha256.init(.{});
    const cwd = std.Io.Dir.cwd();

    const tomls = [_][]const u8{ "system.toml", "packages.toml", "nevras.toml" };
    for (tomls) |name| {
        const path = try std.fs.path.join(alloc, &.{ state_dir, name });
        defer alloc.free(path);

        if (cwd.readFileAlloc(io, path, alloc, .limited(32 * 1024 * 1024))) |bytes| {
            defer alloc.free(bytes);
            hashFmt(&h, "{s}:{d}:", .{ name, bytes.len });
            h.update(bytes);
        } else |err| switch (err) {
            error.FileNotFound => hashFmt(&h, "|{s}:missing", .{path}),
            else => return err,
        }
    }

    var stat_paths: std.ArrayList([]u8) = .empty;
    defer {
        for (stat_paths.items) |p| alloc.free(p);
        stat_paths.deinit(alloc);
    }

    try stat_paths.append(alloc, try std.fs.path.join(alloc, &.{ state_dir, "transaction_history.sqlite" }));
    try stat_paths.append(alloc, try std.fs.path.join(alloc, &.{ state_dir, "transaction_history.sqlite-wal" }));

    var db_found = false;
    const db_names = [_][]const u8{ "rpmdb.sqlite", "Packages", "data.mdb" };
    for (db_names) |name| {
        const path = try std.fs.path.join(alloc, &.{ db_dir, name });
        errdefer alloc.free(path);
        if (cwd.statFile(io, path, .{})) |_| {
            db_found = true;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
        try stat_paths.append(alloc, path);
    }
    if (!db_found) {
        return error.NoRpmDb;
    }

    try stat_paths.append(alloc, try std.fs.path.join(alloc, &.{ db_dir, "rpmdb.sqlite-wal" }));

    for (stat_paths.items) |path| {
        if (cwd.statFile(io, path, .{})) |st| {
            hashFmt(&h, "|{s}:{d}:{d}", .{ path, st.size, st.mtime.nanoseconds });
        } else |err| switch (err) {
            error.FileNotFound => hashFmt(&h, "|{s}:missing", .{path}),
            else => return err,
        }
    }

    var digest: [Sha256.digest_length]u8 = undefined;
    h.final(&digest);
    const hex = std.fmt.bytesToHex(digest, .lower);
    return alloc.dupe(u8, &hex);
}

test "fingerprintDirs handles missing state TOMLs and detects changes" {
    const alloc = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const base_dir = try std.fmt.allocPrint(alloc, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer alloc.free(base_dir);
    const state_dir = try std.fs.path.join(alloc, &.{ base_dir, "state" });
    defer alloc.free(state_dir);
    const db_dir = try std.fs.path.join(alloc, &.{ base_dir, "db" });
    defer alloc.free(db_dir);

    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, state_dir);
    try cwd.createDirPath(io, db_dir);

    // Missing rpmdb returns error.NoRpmDb
    try std.testing.expectError(error.NoRpmDb, fingerprintDirs(alloc, io, state_dir, db_dir));

    // Create rpmdb.sqlite; missing TOMLs should succeed with :missing resilience
    const rpmdb_path = try std.fs.path.join(alloc, &.{ db_dir, "rpmdb.sqlite" });
    defer alloc.free(rpmdb_path);
    try cwd.writeFile(io, .{ .sub_path = rpmdb_path, .data = "sqlite-db" });

    const fp1 = try fingerprintDirs(alloc, io, state_dir, db_dir);
    defer alloc.free(fp1);
    try std.testing.expectEqual(@as(usize, 64), fp1.len);

    // Adding packages.toml changes the fingerprint
    const pkg_toml = try std.fs.path.join(alloc, &.{ state_dir, "packages.toml" });
    defer alloc.free(pkg_toml);
    try cwd.writeFile(io, .{ .sub_path = pkg_toml, .data = "[packages]\n" });

    const fp2 = try fingerprintDirs(alloc, io, state_dir, db_dir);
    defer alloc.free(fp2);
    try std.testing.expect(!std.mem.eql(u8, fp1, fp2));
}
