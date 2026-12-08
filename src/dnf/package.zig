const std = @import("std");
const Allocator = std.mem.Allocator;

/// Package is one user-installed RPM reduced to what DNFscope needs.
pub const Package = struct {
    name: []const u8,
    arch: []const u8,
    evr: []const u8,
    summary: []const u8,
    url: []const u8,
    size: i64,
    install_time: i64,
    reason: []const u8,
    commands: []const []const u8 = &.{},
    has_desktop: bool = false,
    repo: []const u8 = "",
    from_base: bool = false,
    dev_noise: bool = false,
    system_component: bool = false,

    /// Returns the display category for the package: "app", "cli", or "pkg".
    pub fn kindLabel(self: Package) []const u8 {
        if (self.has_desktop) return "app";
        if (self.commands.len > 0) return "cli";
        return "pkg";
    }

    /// Returns the `name.arch` identifier used in libdnf5 state and dependency caches.
    pub fn key(self: Package, alloc: Allocator) ![]u8 {
        return std.fmt.allocPrint(alloc, "{s}.{s}", .{ self.name, self.arch });
    }

    /// Returns the `name.arch|EVR` key used to match installed repository origins.
    pub fn repoKey(self: Package, alloc: Allocator) ![]u8 {
        return std.fmt.allocPrint(alloc, "{s}.{s}|{s}", .{ self.name, self.arch, self.evr });
    }

    /// Frees all heap-allocated strings and slices owned by this Package.
    pub fn deinit(self: Package, alloc: Allocator) void {
        if (self.name.len > 0) alloc.free(self.name);
        if (self.arch.len > 0) alloc.free(self.arch);
        if (self.evr.len > 0) alloc.free(self.evr);
        if (self.summary.len > 0) alloc.free(self.summary);
        if (self.url.len > 0) alloc.free(self.url);
        if (self.reason.len > 0) alloc.free(self.reason);
        if (self.repo.len > 0) alloc.free(self.repo);
        for (self.commands) |cmd| {
            if (cmd.len > 0) alloc.free(cmd);
        }
        if (self.commands.len > 0) alloc.free(self.commands);
    }
};

/// Result of scanning the local RPM database and libdnf5 state.
pub const ScanResult = struct {
    packages: []Package,
    base_found: bool,
    with_repos: bool,

    pub fn deinit(self: *ScanResult, alloc: Allocator) void {
        freePackages(alloc, self.packages);
        self.packages = &.{};
    }
};

/// Frees a slice of Package structs and all their owned fields.
pub fn freePackages(alloc: Allocator, pkgs: []Package) void {
    for (pkgs) |p| {
        p.deinit(alloc);
    }
    if (pkgs.len > 0) alloc.free(pkgs);
}

test "Package kindLabel and keys" {
    const alloc = std.testing.allocator;
    const cmds = [_][]const u8{"rg"};
    const app = Package{
        .name = "firefox",
        .arch = "x86_64",
        .evr = "130.0-1.fc42",
        .summary = "Browser",
        .url = "https://mozilla.org",
        .size = 1000,
        .install_time = 1700000000,
        .reason = "User",
        .has_desktop = true,
    };
    const cli = Package{
        .name = "ripgrep",
        .arch = "x86_64",
        .evr = "14.1.0-1.fc42",
        .summary = "Search",
        .url = "",
        .size = 500,
        .install_time = 1700000000,
        .reason = "User",
        .commands = &cmds,
    };
    const pkg = Package{
        .name = "zlib",
        .arch = "x86_64",
        .evr = "1.3-1.fc42",
        .summary = "Compression",
        .url = "",
        .size = 100,
        .install_time = 1700000000,
        .reason = "User",
    };

    try std.testing.expectEqualStrings("app", app.kindLabel());
    try std.testing.expectEqualStrings("cli", cli.kindLabel());
    try std.testing.expectEqualStrings("pkg", pkg.kindLabel());

    const k = try app.key(alloc);
    defer alloc.free(k);
    try std.testing.expectEqualStrings("firefox.x86_64", k);

    const rk = try app.repoKey(alloc);
    defer alloc.free(rk);
    try std.testing.expectEqualStrings("firefox.x86_64|130.0-1.fc42", rk);
}
