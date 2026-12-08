const std = @import("std");
const Allocator = std.mem.Allocator;
const pkg_mod = @import("package.zig");
const Package = pkg_mod.Package;
const freePackages = pkg_mod.freePackages;

/// Must be bumped when derived detection rules change, even if the JSON shape does not.
pub const cache_schema: u32 = 5;

/// On-disk JSON representation of scanned packages.
pub const CacheFile = struct {
    schema: u32,
    fingerprint: []const u8,
    base_found: bool,
    packages: []Package,

    pub fn deinit(self: *CacheFile, alloc: Allocator) void {
        if (self.fingerprint.len > 0) alloc.free(self.fingerprint);
        freePackages(alloc, self.packages);
        self.fingerprint = "";
        self.packages = &.{};
    }
};

fn getEnv(alloc: Allocator, io: std.Io, name: []const u8) ?[]u8 {
    var file = std.Io.Dir.cwd().openFile(io, "/proc/self/environ", .{}) catch return null;
    defer file.close(io);

    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(alloc);

    var buf: [4096]u8 = undefined;
    while (true) {
        const n = file.readStreaming(io, &.{&buf}) catch return null;
        if (n == 0) break;
        raw.appendSlice(alloc, buf[0..n]) catch return null;
        if (raw.items.len >= 1024 * 1024) break;
    }

    var entries = std.mem.splitScalar(u8, raw.items, 0);
    while (entries.next()) |entry| {
        if (std.mem.indexOfScalar(u8, entry, '=')) |eq| {
            if (std.mem.eql(u8, entry[0..eq], name)) {
                return alloc.dupe(u8, entry[eq + 1 ..]) catch null;
            }
        }
    }
    return null;
}

pub fn resolveCachePath(alloc: Allocator, xdg: ?[]const u8, home: ?[]const u8) ![]u8 {
    if (xdg) |x| {
        if (x.len > 0) {
            return std.fs.path.join(alloc, &.{ x, "dnfscope", "packages.json" });
        }
    }
    if (home) |h| {
        if (h.len > 0) {
            return std.fs.path.join(alloc, &.{ h, ".cache", "dnfscope", "packages.json" });
        }
    }
    return error.NoCacheDir;
}

pub fn cachePath(alloc: Allocator, io: std.Io) ![]u8 {
    const xdg = getEnv(alloc, io, "XDG_CACHE_HOME");
    defer if (xdg) |x| alloc.free(x);
    const home = getEnv(alloc, io, "HOME");
    defer if (home) |h| alloc.free(h);
    return resolveCachePath(alloc, xdg, home);
}

fn clonePackage(alloc: Allocator, src: Package) !Package {
    const name = try alloc.dupe(u8, src.name);
    errdefer alloc.free(name);
    const arch = try alloc.dupe(u8, src.arch);
    errdefer alloc.free(arch);
    const evr = try alloc.dupe(u8, src.evr);
    errdefer alloc.free(evr);
    const summary = try alloc.dupe(u8, src.summary);
    errdefer alloc.free(summary);
    const url = try alloc.dupe(u8, src.url);
    errdefer alloc.free(url);
    const reason = try alloc.dupe(u8, src.reason);
    errdefer alloc.free(reason);
    const repo = try alloc.dupe(u8, src.repo);
    errdefer alloc.free(repo);

    var cmds: [][]const u8 = &.{};
    if (src.commands.len > 0) {
        cmds = try alloc.alloc([]const u8, src.commands.len);
        var initialized: usize = 0;
        errdefer {
            for (cmds[0..initialized]) |c| alloc.free(c);
            alloc.free(cmds);
        }
        for (src.commands, 0..) |c, i| {
            cmds[i] = try alloc.dupe(u8, c);
            initialized += 1;
        }
    }

    return .{
        .name = name,
        .arch = arch,
        .evr = evr,
        .summary = summary,
        .url = url,
        .size = src.size,
        .install_time = src.install_time,
        .reason = reason,
        .commands = cmds,
        .has_desktop = src.has_desktop,
        .repo = repo,
        .from_base = src.from_base,
        .dev_noise = src.dev_noise,
        .system_component = src.system_component,
    };
}

/// Loads and validates the cached package list from `$XDG_CACHE_HOME/dnfscope/packages.json`.
pub fn readCache(alloc: Allocator, io: std.Io) !CacheFile {
    const path = try cachePath(alloc, io);
    defer alloc.free(path);
    return readCacheFromPath(alloc, io, path);
}

pub fn readCacheFromPath(alloc: Allocator, io: std.Io, path: []const u8) !CacheFile {
    const cwd = std.Io.Dir.cwd();
    const bytes = try cwd.readFileAlloc(io, path, alloc, .limited(64 * 1024 * 1024));
    defer alloc.free(bytes);

    var parsed = try std.json.parseFromSlice(CacheFile, alloc, bytes, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    if (parsed.value.schema != cache_schema) {
        return error.CacheSchemaMismatch;
    }

    const fp = try alloc.dupe(u8, parsed.value.fingerprint);
    errdefer alloc.free(fp);

    const pkgs = try alloc.alloc(Package, parsed.value.packages.len);
    var initialized: usize = 0;
    errdefer {
        for (pkgs[0..initialized]) |p| p.deinit(alloc);
        alloc.free(pkgs);
    }
    for (parsed.value.packages, 0..) |p, i| {
        pkgs[i] = try clonePackage(alloc, p);
        initialized += 1;
    }

    return .{
        .schema = parsed.value.schema,
        .fingerprint = fp,
        .base_found = parsed.value.base_found,
        .packages = pkgs,
    };
}

/// Stores the derived package list atomically.
pub fn saveCache(alloc: Allocator, io: std.Io, fp: []const u8, base_found: bool, pkgs: []const Package) !void {
    const path = try cachePath(alloc, io);
    defer alloc.free(path);
    return saveCacheToPath(alloc, io, path, fp, base_found, pkgs);
}

pub fn saveCacheToPath(alloc: Allocator, io: std.Io, path: []const u8, fp: []const u8, base_found: bool, pkgs: []const Package) !void {
    const cwd = std.Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |dir| {
        if (dir.len > 0) {
            try cwd.createDirPath(io, dir);
        }
    }

    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();

    const cf = CacheFile{
        .schema = cache_schema,
        .fingerprint = fp,
        .base_found = base_found,
        .packages = @constCast(pkgs),
    };
    try std.json.Stringify.value(cf, .{}, &out.writer);

    var rand_bytes: [8]u8 = undefined;
    io.random(&rand_bytes);
    const rand_hex = std.fmt.bytesToHex(rand_bytes, .lower);
    const tmp_path = try std.fmt.allocPrint(alloc, "{s}-{s}.tmp", .{ path, rand_hex });
    defer alloc.free(tmp_path);

    {
        var file = try cwd.createFile(io, tmp_path, .{ .truncate = true });
        errdefer cwd.deleteFile(io, tmp_path) catch {};
        try file.writeStreamingAll(io, out.written());
        file.close(io);
    }

    try cwd.rename(tmp_path, cwd, path, io);
}

test "cache round-trip and schema validation" {
    const alloc = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const tmp_path = try std.fmt.allocPrint(alloc, ".zig-cache/tmp/{s}/packages.json", .{tmp.sub_path});
    defer alloc.free(tmp_path);

    const cmds = [_][]const u8{"rg"};
    const pkgs = [_]Package{
        .{
            .name = "ripgrep",
            .arch = "x86_64",
            .evr = "14.1.0-1.fc42",
            .summary = "Line-oriented search tool",
            .url = "https://github.com/BurntSushi/ripgrep",
            .size = 4096,
            .install_time = 1700000123,
            .reason = "User",
            .commands = &cmds,
            .has_desktop = false,
            .repo = "fedora",
            .from_base = false,
            .dev_noise = false,
            .system_component = false,
        },
    };

    try saveCacheToPath(alloc, io, tmp_path, "abc123", true, &pkgs);

    var loaded = try readCacheFromPath(alloc, io, tmp_path);
    defer loaded.deinit(alloc);

    try std.testing.expectEqual(cache_schema, loaded.schema);
    try std.testing.expectEqualStrings("abc123", loaded.fingerprint);
    try std.testing.expect(loaded.base_found);
    try std.testing.expectEqual(@as(usize, 1), loaded.packages.len);
    try std.testing.expectEqualStrings("ripgrep", loaded.packages[0].name);
    try std.testing.expectEqualStrings("rg", loaded.packages[0].commands[0]);
    try std.testing.expectEqualStrings("fedora", loaded.packages[0].repo);

    // Verify schema mismatch is rejected
    const bad_path = try std.fmt.allocPrint(alloc, ".zig-cache/tmp/{s}/bad.json", .{tmp.sub_path});
    defer alloc.free(bad_path);
    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = bad_path,
        .data = "{\"schema\":999,\"fingerprint\":\"x\",\"base_found\":false,\"packages\":[]}",
    });
    try std.testing.expectError(error.CacheSchemaMismatch, readCacheFromPath(alloc, io, bad_path));

    // Verify resolveCachePath and cachePath
    const cp_xdg = try resolveCachePath(alloc, "/tmp/xdg", "/home/user");
    defer alloc.free(cp_xdg);
    try std.testing.expectEqualStrings("/tmp/xdg/dnfscope/packages.json", cp_xdg);

    const cp_home = try resolveCachePath(alloc, null, "/home/user");
    defer alloc.free(cp_home);
    try std.testing.expectEqualStrings("/home/user/.cache/dnfscope/packages.json", cp_home);

    try std.testing.expectError(error.NoCacheDir, resolveCachePath(alloc, null, null));

    if (cachePath(alloc, io)) |cp| {
        defer alloc.free(cp);
        try std.testing.expect(std.mem.endsWith(u8, cp, "/dnfscope/packages.json"));
    } else |err| {
        try std.testing.expectEqual(error.NoCacheDir, err);
    }
}
