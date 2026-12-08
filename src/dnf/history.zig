const std = @import("std");
const Allocator = std.mem.Allocator;

/// SHA-256 of an empty rpmdb, stored as `rpmdb_version_begin` by the very
/// first dnf5 transaction on a fresh install.
pub const empty_rpmdb = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";

pub const BaseResult = struct {
    names: std.StringHashMapUnmanaged(void) = .{},
    found: bool = false,

    pub fn contains(self: BaseResult, key: []const u8) bool {
        return self.names.contains(key);
    }

    pub fn deinit(self: *BaseResult, alloc: Allocator) void {
        var it = self.names.keyIterator();
        while (it.next()) |k| {
            alloc.free(k.*);
        }
        self.names.deinit(alloc);
        self.found = false;
    }
};

const HistListItem = struct {
    id: i64,
};

const HistPkg = struct {
    nevra: []const u8 = "",
    action: []const u8 = "",
};

const HistInfo = struct {
    id: i64,
    description: []const u8 = "",
    rpmdb_version_begin: []const u8 = "",
    status: []const u8 = "",
    packages: []const HistPkg = &.{},
};

fn isValidNameChar(c: u8) bool {
    return (c >= 'A' and c <= 'Z') or
        (c >= 'a' and c <= 'z') or
        (c >= '0' and c <= '9') or
        c == '+' or c == '_' or c == '.' or c == '-';
}

/// Extracts `name.arch` from a NEVRA string like `pkg-1:2.0-3.fc42.x86_64`.
/// Returns null if `nevra` does not match the NEVRA shape.
pub fn nevraKey(alloc: Allocator, nevra: []const u8) !?[]u8 {
    const dot = std.mem.lastIndexOfScalar(u8, nevra, '.') orelse return null;
    const arch = nevra[dot + 1 ..];
    if (arch.len == 0) return null;

    const before_dot = nevra[0..dot];
    const rel_dash = std.mem.lastIndexOfScalar(u8, before_dot, '-') orelse return null;
    const release = before_dot[rel_dash + 1 ..];
    if (release.len == 0 or std.mem.indexOfScalar(u8, release, ':') != null) return null;

    const before_rel = before_dot[0..rel_dash];
    const ver_dash = std.mem.lastIndexOfScalar(u8, before_rel, '-') orelse return null;
    const epoch_ver = before_rel[ver_dash + 1 ..];
    if (epoch_ver.len == 0) return null;

    if (std.mem.indexOfScalar(u8, epoch_ver, ':')) |colon| {
        const epoch = epoch_ver[0..colon];
        const ver = epoch_ver[colon + 1 ..];
        if (epoch.len == 0 or ver.len == 0) return null;
        for (epoch) |c| {
            if (c < '0' or c > '9') return null;
        }
        if (std.mem.indexOfScalar(u8, ver, ':') != null) return null;
    }

    const name = before_rel[0..ver_dash];
    if (name.len == 0) return null;
    for (name) |c| {
        if (!isValidNameChar(c)) return null;
    }

    return try std.fmt.allocPrint(alloc, "{s}.{s}", .{ name, arch });
}

/// Matches image-builder options, not package names such as anaconda or installer.
pub fn isImageBuild(description: []const u8) bool {
    var tok = std.mem.tokenizeAny(u8, description, " \t\r\n");
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(std.heap.page_allocator);

    while (tok.next()) |arg| {
        if (std.mem.eql(u8, arg, "--")) break;
        if (std.mem.startsWith(u8, arg, "--installroot=") and arg.len > "--installroot=".len) {
            return true;
        }
        if (std.mem.eql(u8, arg, "--installroot")) {
            if (tok.next()) |next_arg| {
                if (!std.mem.startsWith(u8, next_arg, "-")) return true;
            }
            continue;
        }
        var config: []const u8 = "";
        if (std.mem.startsWith(u8, arg, "--config=")) {
            config = arg["--config=".len..];
        } else if (std.mem.eql(u8, arg, "--config") or std.mem.eql(u8, arg, "-c")) {
            if (tok.next()) |next_arg| {
                config = next_arg;
            }
        }
        if (config.len > 0) {
            const trimmed = std.mem.trim(u8, config, "\"'");
            if (std.mem.eql(u8, std.fs.path.basename(trimmed), "kiwi_dnf5.config")) {
                return true;
            }
        }
    }
    return false;
}

fn addBaseNames(alloc: Allocator, base: *std.StringHashMapUnmanaged(void), packages: []const HistPkg) !void {
    // Process outgoing records first: upgrades can contain Replaced and Upgrade
    // entries with the same name.arch, in either order.
    for (packages) |p| {
        if (std.mem.eql(u8, p.action, "Remove") or std.mem.eql(u8, p.action, "Replaced")) {
            if (try nevraKey(alloc, p.nevra)) |key| {
                defer alloc.free(key);
                if (base.fetchRemove(key)) |kv| {
                    alloc.free(kv.key);
                }
            }
        }
    }
    for (packages) |p| {
        if (std.mem.eql(u8, p.action, "Install") or
            std.mem.eql(u8, p.action, "Upgrade") or
            std.mem.eql(u8, p.action, "Downgrade") or
            std.mem.eql(u8, p.action, "Reinstall"))
        {
            if (try nevraKey(alloc, p.nevra)) |key| {
                const gop = try base.getOrPut(alloc, key);
                if (gop.found_existing) {
                    alloc.free(key);
                }
            }
        }
    }
}

fn fetchHistoryInfo(alloc: Allocator, io: std.Io, id: i64) !std.json.Parsed([]HistInfo) {
    const id_str = try std.fmt.allocPrint(alloc, "{d}", .{id});
    defer alloc.free(id_str);

    const res = try std.process.run(alloc, io, .{
        .argv = &.{ "dnf5", "history", "info", id_str, "--json" },
    });
    defer alloc.free(res.stdout);
    defer alloc.free(res.stderr);

    if (res.term != .exited or res.term.exited != 0) {
        return error.DnfHistoryFailed;
    }

    const parsed = try std.json.parseFromSlice([]HistInfo, alloc, res.stdout, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
    errdefer parsed.deinit();

    if (parsed.value.len != 1 or parsed.value[0].id != id) {
        return error.UnexpectedHistoryInfo;
    }
    return parsed;
}

/// Returns the `name.arch` keys installed by the base image transactions.
pub fn loadBaseNames(alloc: Allocator, io: std.Io) !BaseResult {
    const res = try std.process.run(alloc, io, .{
        .argv = &.{ "dnf5", "history", "list", "--json" },
    });
    defer alloc.free(res.stdout);
    defer alloc.free(res.stderr);

    if (res.term != .exited or res.term.exited != 0) {
        return error.DnfHistoryFailed;
    }

    var parsed_list = try std.json.parseFromSlice([]HistListItem, alloc, res.stdout, .{
        .ignore_unknown_fields = true,
    });
    defer parsed_list.deinit();

    if (parsed_list.value.len == 0) {
        return .{ .found = false };
    }

    const ids = try alloc.alloc(i64, parsed_list.value.len);
    defer alloc.free(ids);
    for (parsed_list.value, 0..) |item, i| {
        ids[i] = item.id;
    }
    std.mem.sort(i64, ids, {}, std.sort.asc(i64));

    var first = try fetchHistoryInfo(alloc, io, ids[0]);
    defer first.deinit();

    if (!std.mem.eql(u8, first.value[0].rpmdb_version_begin, empty_rpmdb) or
        !std.mem.eql(u8, first.value[0].status, "Ok"))
    {
        return .{ .found = false };
    }

    var out = BaseResult{ .found = true };
    errdefer out.deinit(alloc);

    try addBaseNames(alloc, &out.names, first.value[0].packages);

    var i: usize = 1;
    while (i < ids.len and i <= 3 and ids[i] == ids[i - 1] + 1) : (i += 1) {
        var info = try fetchHistoryInfo(alloc, io, ids[i]);
        defer info.deinit();

        if (!isImageBuild(info.value[0].description)) break;
        if (!std.mem.eql(u8, info.value[0].status, "Ok")) {
            return error.ImageTransactionFailed;
        }
        try addBaseNames(alloc, &out.names, info.value[0].packages);
    }

    return out;
}

test "nevraKey and isImageBuild" {
    const alloc = std.testing.allocator;

    const k1 = (try nevraKey(alloc, "glibc-2.38-1.fc45.x86_64")).?;
    defer alloc.free(k1);
    try std.testing.expectEqualStrings("glibc.x86_64", k1);

    const k2 = (try nevraKey(alloc, "vim-enhanced-2:9.1.0-1.fc42.aarch64")).?;
    defer alloc.free(k2);
    try std.testing.expectEqualStrings("vim-enhanced.aarch64", k2);

    try std.testing.expect((try nevraKey(alloc, "invalid")) == null);

    try std.testing.expect(isImageBuild("dnf5 --installroot=/mnt/sysimage install @core"));
    try std.testing.expect(isImageBuild("dnf5 --config /tmp/kiwi_dnf5.config install bash"));
    try std.testing.expect(!isImageBuild("dnf5 install anaconda"));

    // Verify HistInfo JSON parsing with .allocate = .alloc_always survives input buffer free
    const json_buf = try alloc.dupe(u8, "[{\"id\":1,\"description\":\"dnf5 --installroot=/mnt install core\",\"rpmdb_version_begin\":\"" ++ empty_rpmdb ++ "\",\"status\":\"Ok\",\"packages\":[{\"nevra\":\"bash-5.2-1.fc42.x86_64\",\"action\":\"Install\"}]}]");
    var parsed = try std.json.parseFromSlice([]HistInfo, alloc, json_buf, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
    alloc.free(json_buf);
    defer parsed.deinit();

    try std.testing.expectEqual(@as(usize, 1), parsed.value.len);
    try std.testing.expectEqualStrings("Ok", parsed.value[0].status);
    try std.testing.expectEqualStrings("bash-5.2-1.fc42.x86_64", parsed.value[0].packages[0].nevra);
}
