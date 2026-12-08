const std = @import("std");
const Allocator = std.mem.Allocator;

/// Yields the same `name.arch|VERSION-RELEASE` key that the rpm scan uses,
/// plus the repository the installed build originally came from.
pub const repo_query_format = "%{name}.%{arch}|%{version}-%{release}|%{from_repo}\n";

pub const RepoMap = struct {
    map: std.StringHashMapUnmanaged([]const u8) = .{},

    pub fn get(self: RepoMap, repo_key: []const u8) ?[]const u8 {
        return self.map.get(repo_key);
    }

    pub fn deinit(self: *RepoMap, alloc: Allocator) void {
        var it = self.map.iterator();
        while (it.next()) |entry| {
            alloc.free(entry.key_ptr.*);
            alloc.free(entry.value_ptr.*);
        }
        self.map.deinit(alloc);
    }
};

/// Maps `name.arch|EVR` to the repository that installed that build.
pub fn loadInstalledRepos(alloc: Allocator, io: std.Io) !RepoMap {
    const res = try std.process.run(alloc, io, .{
        .argv = &.{ "dnf5", "repoquery", "--installed", "--queryformat", repo_query_format },
    });
    defer alloc.free(res.stdout);
    defer alloc.free(res.stderr);

    if (res.term != .exited or res.term.exited != 0) {
        return error.RepoQueryFailed;
    }
    return parseInstalledRepos(alloc, res.stdout);
}

pub fn parseInstalledRepos(alloc: Allocator, output: []const u8) !RepoMap {
    var out = RepoMap{};
    errdefer out.deinit(alloc);

    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        const sep = std.mem.lastIndexOfScalar(u8, line, '|') orelse continue;
        if (sep == 0) continue;

        const repo = line[sep + 1 ..];
        if (repo.len == 0 or repo[0] == '@') continue; // @System / @commandline are not real origins

        const key = line[0..sep];
        const gop = try out.map.getOrPut(alloc, key);
        if (gop.found_existing) {
            const v = try alloc.dupe(u8, repo);
            alloc.free(gop.value_ptr.*);
            gop.value_ptr.* = v;
        } else {
            const k = try alloc.dupe(u8, key);
            errdefer alloc.free(k);
            const v = try alloc.dupe(u8, repo);
            gop.key_ptr.* = k;
            gop.value_ptr.* = v;
        }
    }
    return out;
}

test "parseInstalledRepos filters pseudo and empty origins" {
    const alloc = std.testing.allocator;
    const sample =
        "fd-find.x86_64|9.1.0-1.fc45|updates\n" ++
        "gum.x86_64|0.1.0-1.fc45|@commandline\n" ++
        "systemd.x86_64|257-1.fc45|@System\n" ++
        "local.x86_64|1-1|\n" ++
        "code.x86_64|1.145.2-1793945328.el8|code\n";

    var repos = try parseInstalledRepos(alloc, sample);
    defer repos.deinit(alloc);

    try std.testing.expectEqual(@as(usize, 2), repos.map.count());
    try std.testing.expectEqualStrings("updates", repos.get("fd-find.x86_64|9.1.0-1.fc45").?);
    try std.testing.expectEqualStrings("code", repos.get("code.x86_64|1.145.2-1793945328.el8").?);
    try std.testing.expect(repos.get("gum.x86_64|0.1.0-1.fc45") == null);
    try std.testing.expect(repos.get("systemd.x86_64|257-1.fc45") == null);
    try std.testing.expect(repos.get("local.x86_64|1-1") == null);
}
