const std = @import("std");
const Allocator = std.mem.Allocator;
const Package = @import("package.zig").Package;

/// Visibility filter toggles exposed in the TUI (a/b/v).
pub const Filters = struct {
    all_user: bool = false,
    include_base: bool = false,
    show_dev: bool = false,

    /// Reports whether `p` passes the configured visibility filters.
    pub fn allows(self: Filters, p: Package) bool {
        if (!self.include_base and p.from_base) return false;
        if (!self.show_dev and p.dev_noise) return false;
        if (!self.all_user and p.system_component) return false;
        if (!self.all_user and !p.has_desktop and p.commands.len == 0) return false;
        return true;
    }
};

/// Selects the field used to order visible packages.
pub const SortMode = enum(u2) {
    date = 0,
    name = 1,
    size = 2,
    type = 3,

    pub fn label(self: SortMode) []const u8 {
        return switch (self) {
            .date => "date",
            .name => "name",
            .size => "size",
            .type => "type",
        };
    }

    pub fn next(self: SortMode) SortMode {
        return @fromBackingInt(@intCast(@as(u2, @intCast((@as(u8, @backingInt(self)) + 1) % 4))));
    }
};

/// Total number of KindFilter tabs.
pub const kind_count: usize = 4;

/// Type tab: all, apps, cli tools, or everything else.
pub const KindFilter = enum(u2) {
    all = 0,
    app = 1,
    cli = 2,
    pkg = 3,

    pub fn next(self: KindFilter, delta: i32) KindFilter {
        const cur: i32 = @intCast(@backingInt(self));
        const n: i32 = @intCast(kind_count);
        const idx: u2 = @intCast(@mod(cur + delta, n));
        return @fromBackingInt(@intCast(idx));
    }

    pub fn label(self: KindFilter) []const u8 {
        return switch (self) {
            .all => "all",
            .app => "app",
            .cli => "cli",
            .pkg => "pkg",
        };
    }
};

/// Returns the KindFilter bucket for `p`.
pub fn kindOf(p: Package) KindFilter {
    if (p.has_desktop) return .app;
    if (p.commands.len > 0) return .cli;
    return .pkg;
}

pub fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return true;
    }
    return false;
}

/// Reports whether `p` matches the search query `query` (case-insensitive).
pub fn matches(p: Package, query: []const u8) bool {
    const q = std.mem.trim(u8, query, " \t\r\n");
    if (q.len == 0) return true;
    if (containsIgnoreCase(p.name, q)) return true;
    if (containsIgnoreCase(p.summary, q)) return true;
    if (containsIgnoreCase(p.repo, q)) return true;
    for (p.commands) |cmd| {
        if (containsIgnoreCase(cmd, q)) return true;
    }
    return false;
}

/// Orders two packages according to `mode` and `desc` (for `lessThan` in sort).
pub fn comparePackages(a: Package, b: Package, mode: SortMode, desc: bool) bool {
    const ord: std.math.Order = switch (mode) {
        .name => std.mem.order(u8, a.name, b.name),
        .size => std.math.order(a.size, b.size),
        .type => blk: {
            const k = std.mem.order(u8, a.kindLabel(), b.kindLabel());
            break :blk if (k != .eq) k else std.mem.order(u8, a.name, b.name);
        },
        .date => std.math.order(a.install_time, b.install_time),
    };
    return if (desc) ord == .gt else ord == .lt;
}

const SortContext = struct {
    mode: SortMode,
    desc: bool,
};

fn lessThan(ctx: SortContext, a: Package, b: Package) bool {
    return comparePackages(a, b, ctx.mode, ctx.desc);
}

/// Filters `all` into `dst` (reusing its capacity), sorts stably, and returns
/// per-kind counts `[all, app, cli, pkg]` computed before the `kind` tab is applied.
pub fn filterAndSort(
    alloc: Allocator,
    dst: *std.ArrayList(Package),
    all: []const Package,
    filters: Filters,
    kind: KindFilter,
    query: []const u8,
    sort_mode: SortMode,
    sort_desc: bool,
) ![kind_count]usize {
    dst.clearRetainingCapacity();
    const q = std.mem.trim(u8, query, " \t\r\n");
    var counts = [_]usize{ 0, 0, 0, 0 };

    for (all) |p| {
        if (!filters.allows(p)) continue;
        if (q.len > 0 and !matches(p, q)) continue;
        const k = kindOf(p);
        counts[@backingInt(KindFilter.all)] += 1;
        counts[@backingInt(k)] += 1;
        if (kind != .all and kind != k) continue;
        try dst.append(alloc, p);
    }

    std.sort.block(Package, dst.items, SortContext{ .mode = sort_mode, .desc = sort_desc }, lessThan);
    return counts;
}

test "Filters, SortMode, KindFilter, and filterAndSort" {
    const alloc = std.testing.allocator;
    const cmds = [_][]const u8{"fd"};
    const all = [_]Package{
        .{ .name = "firefox", .arch = "x86_64", .evr = "1-1", .summary = "Web browser", .url = "", .size = 200, .install_time = 10, .reason = "User", .has_desktop = true, .repo = "updates" },
        .{ .name = "fd-find", .arch = "x86_64", .evr = "9-1", .summary = "Fast find", .url = "", .size = 50, .install_time = 30, .reason = "User", .commands = &cmds, .repo = "fedora" },
        .{ .name = "zlib-devel", .arch = "x86_64", .evr = "1-1", .summary = "Dev files", .url = "", .size = 10, .install_time = 20, .reason = "User", .dev_noise = true },
        .{ .name = "glibc", .arch = "x86_64", .evr = "2-1", .summary = "C lib", .url = "", .size = 500, .install_time = 5, .reason = "User", .from_base = true },
    };

    var dst: std.ArrayList(Package) = .empty;
    defer dst.deinit(alloc);

    const counts = try filterAndSort(alloc, &dst, &all, .{}, .all, "", .name, false);
    try std.testing.expectEqual([4]usize{ 2, 1, 1, 0 }, counts);
    try std.testing.expectEqual(@as(usize, 2), dst.items.len);
    try std.testing.expectEqualStrings("fd-find", dst.items[0].name);
    try std.testing.expectEqualStrings("firefox", dst.items[1].name);

    try std.testing.expect(matches(all[0], "UPDATES"));
    try std.testing.expect(!matches(all[0], "copr"));
    try std.testing.expectEqual(KindFilter.pkg, KindFilter.all.next(-1));
    try std.testing.expectEqual(SortMode.name, SortMode.date.next());
}
