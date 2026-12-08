const std = @import("std");
const Allocator = std.mem.Allocator;
const pkg_mod = @import("package.zig");
const Package = pkg_mod.Package;
const ScanResult = pkg_mod.ScanResult;
const freePackages = pkg_mod.freePackages;
const reasons_mod = @import("reasons.zig");
const ReasonMap = reasons_mod.ReasonMap;
const isUserReason = reasons_mod.isUserReason;
const history_mod = @import("history.zig");
const BaseResult = history_mod.BaseResult;
const repos_mod = @import("repos.zig");
const RepoMap = repos_mod.RepoMap;
const containsIgnoreCase = @import("filters.zig").containsIgnoreCase;

/// One rpm call yields metadata plus every file owned by every package.
pub const rpm_query_format = "\x01%{NAME}\t%{ARCH}\t%{VERSION}-%{RELEASE}\t%{SIZE}\t%{INSTALLTIME}\t%{SUMMARY}\t%{URL}\n[%{FILENAMES}\t%{FILEMODES}\n]";

const system_components = [_][]const u8{
    "sddm",
    "qt6ct",
    "darkly",
    "jemalloc",
    "quickshell",
    "polkit-kde",
    "plasma-browser-integration",
    "kf6-kconfig",
};

pub fn isSystemComponent(name: []const u8) bool {
    for (system_components) |sc| {
        if (std.mem.eql(u8, name, sc)) return true;
    }
    return false;
}

pub fn isDevNoise(name: []const u8, summary: []const u8) bool {
    const dev_suffixes = [_][]const u8{
        "-devel",
        "-static",
        "-headers",
        "-debuginfo",
        "-debugsource",
        "-docs",
        "-doc",
        "-libs",
    };
    for (dev_suffixes) |sfx| {
        if (std.ascii.endsWithIgnoreCase(name, sfx)) return true;
    }
    if (containsIgnoreCase(name, "-langpack")) return true;

    const dev_prefixes = [_][]const u8{
        "development files",
        "header files",
        "libraries and headers",
        "static libraries",
        "documentation for",
        "language packs",
    };
    for (dev_prefixes) |pfx| {
        if (std.ascii.startsWithIgnoreCase(summary, pfx)) return true;
    }
    return false;
}

pub fn isBinPath(path: []const u8) bool {
    const prefixes = [_][]const u8{
        "/usr/local/sbin/",
        "/usr/local/bin/",
        "/usr/sbin/",
        "/usr/bin/",
        "/sbin/",
        "/bin/",
    };
    for (prefixes) |pfx| {
        if (std.mem.startsWith(u8, path, pfx)) {
            const rest = path[pfx.len..];
            return rest.len > 0 and std.mem.indexOfScalar(u8, rest, '/') == null;
        }
    }
    return false;
}

fn executableFileOnDisk(io: std.Io, path: []const u8) bool {
    const st = std.Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return st.kind == .file and (st.permissions.toMode() & 0o111) != 0;
}

const MutablePkg = struct {
    name: []const u8,
    arch: []const u8,
    evr: []const u8,
    summary: []const u8,
    url: []const u8,
    size: i64,
    install_time: i64,
    reason: []const u8,
    commands: std.ArrayList([]const u8) = .empty,
    has_desktop: bool = false,
    from_base: bool = false,

    fn deinit(self: *MutablePkg, alloc: Allocator) void {
        alloc.free(self.name);
        alloc.free(self.arch);
        alloc.free(self.evr);
        alloc.free(self.summary);
        alloc.free(self.url);
        alloc.free(self.reason);
        for (self.commands.items) |c| alloc.free(c);
        self.commands.deinit(alloc);
    }
};

fn addFile(
    alloc: Allocator,
    io: std.Io,
    p: *MutablePkg,
    path: []const u8,
    mode: u64,
    executable_fn: *const fn (std.Io, []const u8) bool,
) !void {
    if (!p.has_desktop and std.mem.endsWith(u8, path, ".desktop") and std.mem.indexOf(u8, path, "/share/applications/") != null) {
        p.has_desktop = true;
    }
    if (!isBinPath(path)) return;

    const file_type: u64 = 0o170000;
    const regular_exec = (mode & file_type) == 0o100000 and (mode & 0o111) != 0;
    // Alternatives-managed %ghost files can be recorded as non-executable
    // regular files even though their installed paths are executable symlinks.
    const check_installed = (mode & file_type) == 0o120000 or ((mode & file_type) == 0o100000 and !regular_exec);
    const installed_exec = check_installed and executable_fn(io, path);
    if (regular_exec or installed_exec) {
        try p.commands.append(alloc, try alloc.dupe(u8, std.fs.path.basename(path)));
    }
}

pub fn parseRPM(
    alloc: Allocator,
    io: std.Io,
    data: []const u8,
    reasons: ReasonMap,
    base: BaseResult,
    executable_fn: *const fn (std.Io, []const u8) bool,
) ![]Package {
    var list: std.ArrayList(MutablePkg) = .empty;
    errdefer {
        for (list.items) |*item| item.deinit(alloc);
        list.deinit(alloc);
    }

    var idx: ?usize = null;
    var lines = std.mem.splitScalar(u8, data, '\n');

    while (lines.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        if (line.len == 0) continue;

        if (line[0] == '/') {
            if (idx) |i| {
                const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.InvalidFileModeRecord;
                const path = line[0..tab];
                const mode_text = line[tab + 1 ..];
                const mode = std.fmt.parseUnsigned(u32, mode_text, 10) catch return error.InvalidFileModeRecord;
                try addFile(alloc, io, &list.items[i], path, mode, executable_fn);
            }
            continue;
        }
        if (line[0] != 0x01) continue;

        var fields: [7][]const u8 = undefined;
        var count: usize = 0;
        var rest = line[1..];
        while (count < 6) : (count += 1) {
            const tab = std.mem.indexOfScalar(u8, rest, '\t') orelse break;
            fields[count] = rest[0..tab];
            rest = rest[tab + 1 ..];
        }
        if (count != 6) {
            idx = null;
            continue;
        }
        fields[6] = rest;

        const name = fields[0];
        const arch = fields[1];
        const evr = fields[2];
        const key = try std.fmt.allocPrint(alloc, "{s}.{s}", .{ name, arch });
        defer alloc.free(key);

        const in_base = base.contains(key);
        var reason = reasons.get(key) orelse "";
        if (reason.len == 0 and base.found and !in_base and !std.mem.eql(u8, name, "gpg-pubkey")) {
            reason = "Untracked";
        }
        if (!isUserReason(reason) and !std.mem.eql(u8, reason, "Untracked")) {
            idx = null;
            continue;
        }

        const size = std.fmt.parseInt(i64, fields[3], 10) catch 0;
        const install_time = std.fmt.parseInt(i64, fields[4], 10) catch 0;

        const n_copy = try alloc.dupe(u8, name);
        errdefer alloc.free(n_copy);
        const a_copy = try alloc.dupe(u8, arch);
        errdefer alloc.free(a_copy);
        const e_copy = try alloc.dupe(u8, evr);
        errdefer alloc.free(e_copy);
        const s_copy = try alloc.dupe(u8, fields[5]);
        errdefer alloc.free(s_copy);
        const u_copy = try alloc.dupe(u8, fields[6]);
        errdefer alloc.free(u_copy);
        const r_copy = try alloc.dupe(u8, reason);
        errdefer alloc.free(r_copy);

        try list.append(alloc, .{
            .name = n_copy,
            .arch = a_copy,
            .evr = e_copy,
            .summary = s_copy,
            .url = u_copy,
            .size = size,
            .install_time = install_time,
            .reason = r_copy,
            .from_base = in_base,
        });
        idx = list.items.len - 1;
    }

    const out = try alloc.alloc(Package, list.items.len);
    var initialized: usize = 0;
    errdefer {
        freePackages(alloc, out[0..initialized]);
        alloc.free(out);
    }

    for (list.items, 0..) |*m, i| {
        const cmds = try dedupSortCommands(alloc, &m.commands);
        out[i] = .{
            .name = m.name,
            .arch = m.arch,
            .evr = m.evr,
            .summary = m.summary,
            .url = m.url,
            .size = m.size,
            .install_time = m.install_time,
            .reason = m.reason,
            .commands = cmds,
            .has_desktop = m.has_desktop,
            .from_base = m.from_base,
            .dev_noise = isDevNoise(m.name, m.summary),
            .system_component = isSystemComponent(m.name),
        };
        initialized += 1;
    }
    list.deinit(alloc);
    return out;
}

fn strLessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn dedupSortCommands(alloc: Allocator, cmds: *std.ArrayList([]const u8)) ![]const []const u8 {
    if (cmds.items.len == 0) {
        cmds.deinit(alloc);
        return &.{};
    }
    if (cmds.items.len > 1) {
        std.mem.sort([]const u8, cmds.items, {}, strLessThan);
        var write_idx: usize = 1;
        for (cmds.items[1..]) |c| {
            if (std.mem.eql(u8, c, cmds.items[write_idx - 1])) {
                alloc.free(c);
            } else {
                cmds.items[write_idx] = c;
                write_idx += 1;
            }
        }
        cmds.shrinkRetainingCapacity(write_idx);
    }
    return cmds.toOwnedSlice(alloc);
}

fn installTimeDesc(_: void, a: Package, b: Package) bool {
    return a.install_time > b.install_time;
}

fn finishPackages(alloc: Allocator, pkgs: []Package, repos: ?RepoMap) !void {
    if (repos) |rm| {
        for (pkgs) |*p| {
            const rk = try p.repoKey(alloc);
            defer alloc.free(rk);
            if (rm.get(rk)) |repo| {
                p.repo = try alloc.dupe(u8, repo);
            }
        }
    }
    std.sort.block(Package, pkgs, {}, installTimeDesc);
}

const RepoThreadCtx = struct {
    alloc: Allocator,
    io: std.Io,
    repos: ?RepoMap = null,
};

fn fetchReposThread(ctx: *RepoThreadCtx) void {
    ctx.repos = repos_mod.loadInstalledRepos(ctx.alloc, ctx.io) catch null;
}

/// Scans the rpmdb once and keeps only user-installed / untracked non-base packages.
pub fn buildPackages(alloc: Allocator, io: std.Io, include_repos: bool) !ScanResult {
    var reasons = try reasons_mod.loadReasons(alloc, io);
    defer reasons.deinit(alloc);

    var base = history_mod.loadBaseNames(alloc, io) catch BaseResult{};
    defer base.deinit(alloc);

    var repo_ctx = RepoThreadCtx{ .alloc = alloc, .io = io };
    var repo_thread: ?std.Thread = null;
    if (include_repos) {
        repo_thread = std.Thread.spawn(.{}, fetchReposThread, .{&repo_ctx}) catch null;
    }

    const rpm_res = std.process.run(alloc, io, .{
        .argv = &.{ "rpm", "-qa", "--qf", rpm_query_format },
    }) catch |err| {
        if (repo_thread) |t| t.join();
        if (repo_ctx.repos) |*rm| rm.deinit(alloc);
        return err;
    };
    defer alloc.free(rpm_res.stdout);
    defer alloc.free(rpm_res.stderr);

    if (repo_thread) |t| {
        t.join();
    } else if (include_repos) {
        fetchReposThread(&repo_ctx);
    }
    defer if (repo_ctx.repos) |*rm| rm.deinit(alloc);

    if (rpm_res.term != .exited or rpm_res.term.exited != 0) {
        return error.RpmQueryFailed;
    }

    const pkgs = try parseRPM(alloc, io, rpm_res.stdout, reasons, base, executableFileOnDisk);
    errdefer freePackages(alloc, pkgs);

    try finishPackages(alloc, pkgs, repo_ctx.repos);

    return .{
        .packages = pkgs,
        .base_found = base.found,
        .with_repos = repo_ctx.repos != null,
    };
}

fn alwaysExecutable(_: std.Io, _: []const u8) bool {
    return true;
}

test "parseRPM untracked, base, and dependency filtering" {
    const alloc = std.testing.allocator;
    const io = std.testing.io;

    var reasons = ReasonMap{};
    defer reasons.deinit(alloc);

    var base = BaseResult{ .found = true };
    defer base.deinit(alloc);

    const input = "\x01patch\tnoarch\t2.7.6-14.fc45\t1024\t1700000000\tGNU patch tool\thttps://example.invalid\n/usr/bin/patch\t33188\n";
    const pkgs = try parseRPM(alloc, io, input, reasons, base, alwaysExecutable);
    defer freePackages(alloc, pkgs);

    try std.testing.expectEqual(@as(usize, 1), pkgs.len);
    try std.testing.expectEqualStrings("Untracked", pkgs[0].reason);
    try std.testing.expect(!pkgs[0].from_base);
    try std.testing.expectEqualStrings("patch", pkgs[0].commands[0]);

    // Base package excluded when untracked
    try base.names.put(alloc, try alloc.dupe(u8, "patch.noarch"), {});
    const pkgs_base = try parseRPM(alloc, io, input, reasons, base, alwaysExecutable);
    defer freePackages(alloc, pkgs_base);
    try std.testing.expectEqual(@as(usize, 0), pkgs_base.len);

    // Tracked Dependency excluded
    try reasons.map.put(alloc, try alloc.dupe(u8, "libexample.x86_64"), try alloc.dupe(u8, "Dependency"));
    const dep_input = "\x01libexample\tx86_64\t1.0-1.fc45\t1024\t1700000000\tA library\thttps://example.invalid\n/usr/lib64/libexample.so\t33188\n";
    const pkgs_dep = try parseRPM(alloc, io, dep_input, reasons, base, alwaysExecutable);
    defer freePackages(alloc, pkgs_dep);
    try std.testing.expectEqual(@as(usize, 0), pkgs_dep.len);
}
