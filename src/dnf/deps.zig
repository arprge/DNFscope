const std = @import("std");
const Allocator = std.mem.Allocator;
const Package = @import("package.zig").Package;
const nevraKey = @import("history.zig").nevraKey;
const containsIgnoreCase = @import("filters.zig").containsIgnoreCase;

/// Selects which dependency direction is displayed for a package.
pub const DependencyMode = enum(u2) {
    none = 0,
    requires = 1,
    required_by = 2,

    pub fn label(self: DependencyMode) []const u8 {
        return switch (self) {
            .none => "none",
            .requires => "requires",
            .required_by => "required by",
        };
    }

    pub fn next(self: DependencyMode) DependencyMode {
        return @fromBackingInt(@intCast((@backingInt(self) + 1) % 3));
    }
};

/// Holds the parsed forward and reverse dependencies for one package.
pub const DependencyResult = struct {
    requires: []const []const u8 = &.{},
    required_by: []const []const u8 = &.{},
    err: ?[]const u8 = null,

    /// Returns the number of lines rendered for the given dependency mode.
    pub fn lineCount(self: DependencyResult, mode: DependencyMode) usize {
        return switch (mode) {
            .requires => self.requires.len + 1,
            .required_by => self.required_by.len + 1,
            .none => 0,
        };
    }

    pub fn deinit(self: *DependencyResult, alloc: Allocator) void {
        for (self.requires) |s| alloc.free(s);
        if (self.requires.len > 0) alloc.free(self.requires);
        for (self.required_by) |s| alloc.free(s);
        if (self.required_by.len > 0) alloc.free(self.required_by);
        if (self.err) |e| alloc.free(e);
        self.requires = &.{};
        self.required_by = &.{};
        self.err = null;
    }
};

pub fn archProvidesTag(arch: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, arch, "x86_64")) return "(x86-64)";
    if (std.mem.eql(u8, arch, "i686")) return "(x86-32)";
    if (std.mem.eql(u8, arch, "aarch64")) return "(aarch-64)";
    if (std.mem.eql(u8, arch, "ppc64le")) return "(ppc-64)";
    if (std.mem.eql(u8, arch, "s390x")) return "(s390-64)";
    return null;
}

const ReverseCtx = struct {
    alloc: Allocator,
    io: std.Io,
    name: []const u8,
    arch: []const u8,
    key: []const u8,
    result: []const []const u8 = &.{},
};

fn runReverseQuery(ctx: *ReverseCtx) void {
    var argv_buf: [4][]const u8 = undefined;
    var argc: usize = 3;
    argv_buf[0] = "rpm";
    argv_buf[1] = "-q";
    argv_buf[2] = "--whatrequires";

    var tagged_buf: ?[]u8 = null;
    defer if (tagged_buf) |t| ctx.alloc.free(t);

    if (archProvidesTag(ctx.arch)) |tag| {
        tagged_buf = std.fmt.allocPrint(ctx.alloc, "{s}{s}", .{ ctx.name, tag }) catch null;
        if (tagged_buf) |t| {
            argv_buf[3] = t;
            argc = 4;
        }
    }

    const res = std.process.run(ctx.alloc, ctx.io, .{
        .argv = argv_buf[0..argc],
    }) catch return;
    defer ctx.alloc.free(res.stdout);
    defer ctx.alloc.free(res.stderr);

    ctx.result = parseRequiredBy(ctx.alloc, res.stdout, ctx.key) catch &.{};
}

/// Reads the selected package's forward (`--requires`) and reverse (`--whatrequires`)
/// dependencies concurrently.
pub fn loadDependencies(alloc: Allocator, io: std.Io, p: Package) DependencyResult {
    const key = p.key(alloc) catch |err| {
        return .{ .err = std.fmt.allocPrint(alloc, "rpm requirements: {s}", .{@errorName(err)}) catch null };
    };
    defer alloc.free(key);

    var rev_ctx = ReverseCtx{
        .alloc = alloc,
        .io = io,
        .name = p.name,
        .arch = p.arch,
        .key = key,
    };
    const rev_thread = std.Thread.spawn(.{}, runReverseQuery, .{&rev_ctx}) catch null;

    const req_res = std.process.run(alloc, io, .{
        .argv = &.{ "rpm", "-q", "--requires", key },
    }) catch |err| {
        if (rev_thread) |t| t.join();
        for (rev_ctx.result) |s| alloc.free(s);
        if (rev_ctx.result.len > 0) alloc.free(rev_ctx.result);
        return .{ .err = std.fmt.allocPrint(alloc, "rpm requirements: {s}", .{@errorName(err)}) catch null };
    };
    defer alloc.free(req_res.stdout);
    defer alloc.free(req_res.stderr);

    if (rev_thread) |t| {
        t.join();
    } else {
        runReverseQuery(&rev_ctx);
    }

    if (req_res.term != .exited or req_res.term.exited != 0) {
        for (rev_ctx.result) |s| alloc.free(s);
        if (rev_ctx.result.len > 0) alloc.free(rev_ctx.result);
        return .{ .err = alloc.dupe(u8, "rpm requirements query failed") catch null };
    }

    const reqs = parseDependencies(alloc, req_res.stdout) catch |err| {
        for (rev_ctx.result) |s| alloc.free(s);
        if (rev_ctx.result.len > 0) alloc.free(rev_ctx.result);
        return .{ .err = std.fmt.allocPrint(alloc, "parse requirements: {s}", .{@errorName(err)}) catch null };
    };

    return .{
        .requires = reqs,
        .required_by = rev_ctx.result,
        .err = null,
    };
}

/// Direct RPM requirements are more useful to people than implementation
/// capabilities such as `libfoo.so`. Present direct names first.
fn dependencyRank(req: []const u8) u8 {
    if (containsIgnoreCase(req, ".so") or std.mem.indexOf(u8, req, "()") != null) {
        return 2;
    }
    if (std.mem.startsWith(u8, req, "/") or std.ascii.startsWithIgnoreCase(req, "pkgconfig(")) {
        return 1;
    }
    return 0;
}

fn depLessThan(_: void, a: []const u8, b: []const u8) bool {
    const ra = dependencyRank(a);
    const rb = dependencyRank(b);
    if (ra != rb) return ra < rb;
    return std.ascii.orderIgnoreCase(a, b) == .lt;
}

pub fn parseDependencies(alloc: Allocator, output: []const u8) ![][]const u8 {
    var seen: std.StringHashMapUnmanaged(void) = .{};
    defer seen.deinit(alloc);

    var list: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (list.items) |s| alloc.free(s);
        list.deinit(alloc);
    }

    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.startsWith(u8, line, "rpmlib(")) continue;
        if (seen.contains(line)) continue;

        const copy = try alloc.dupe(u8, line);
        errdefer alloc.free(copy);
        try seen.put(alloc, copy, {});
        try list.append(alloc, copy);
    }

    std.mem.sort([]const u8, list.items, {}, depLessThan);
    return list.toOwnedSlice(alloc);
}

fn strLessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

pub fn parseRequiredBy(alloc: Allocator, output: []const u8, self_key: []const u8) ![][]const u8 {
    var seen: std.StringHashMapUnmanaged(void) = .{};
    defer seen.deinit(alloc);

    var list: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (list.items) |s| alloc.free(s);
        list.deinit(alloc);
    }

    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.startsWith(u8, line, "no package requires ")) continue;

        const key = (try nevraKey(alloc, line)) orelse continue;
        defer alloc.free(key);
        if (std.mem.eql(u8, key, self_key)) continue;

        if (seen.contains(line)) continue;
        const copy = try alloc.dupe(u8, line);
        errdefer alloc.free(copy);
        try seen.put(alloc, copy, {});
        try list.append(alloc, copy);
    }

    std.mem.sort([]const u8, list.items, {}, strLessThan);
    return list.toOwnedSlice(alloc);
}

test "parseDependencies, parseRequiredBy, and archProvidesTag" {
    const alloc = std.testing.allocator;

    const deps = try parseDependencies(alloc, "glibc >= 2.38\nrpmlib(CompressedFileNames) <= 3.0.4-1\naardvark.so.1()(64bit)\nglibc >= 2.38\n");
    defer {
        for (deps) |s| alloc.free(s);
        alloc.free(deps);
    }
    try std.testing.expectEqual(@as(usize, 2), deps.len);
    try std.testing.expectEqualStrings("glibc >= 2.38", deps[0]);
    try std.testing.expectEqualStrings("aardvark.so.1()(64bit)", deps[1]);

    const req_by = try parseRequiredBy(alloc, "no package requires example\nexample-1.0-1.fc45.x86_64\nconsumer-1.0-1.fc45.x86_64\nconsumer-1.0-1.fc45.x86_64\n", "example.x86_64");
    defer {
        for (req_by) |s| alloc.free(s);
        alloc.free(req_by);
    }
    try std.testing.expectEqual(@as(usize, 1), req_by.len);
    try std.testing.expectEqualStrings("consumer-1.0-1.fc45.x86_64", req_by[0]);

    try std.testing.expectEqualStrings("(x86-64)", archProvidesTag("x86_64").?);
    try std.testing.expectEqualStrings("(x86-32)", archProvidesTag("i686").?);
    try std.testing.expectEqualStrings("(aarch-64)", archProvidesTag("aarch64").?);
    try std.testing.expectEqualStrings("(ppc-64)", archProvidesTag("ppc64le").?);
    try std.testing.expectEqualStrings("(s390-64)", archProvidesTag("s390x").?);
    try std.testing.expect(archProvidesTag("noarch") == null);
}
