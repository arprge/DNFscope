const std = @import("std");
const Allocator = std.mem.Allocator;
const dnf = @import("dnf");
const format = @import("format.zig");

pub const ListOptions = struct {
    all_user: bool = false,
    kind: dnf.KindFilter = .all,
    sort_mode: dnf.SortMode = .date,
};

pub fn runList(
    alloc: Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err_out: *std.Io.Writer,
    opts: ListOptions,
) !void {
    const fp_opt: ?[]u8 = dnf.fingerprint(alloc, io) catch null;
    defer if (fp_opt) |fp| alloc.free(fp);

    var pkgs: []dnf.Package = &.{};
    var base_found = false;
    var from_cache = false;

    var cache_opt: ?dnf.CacheFile = dnf.readCache(alloc, io) catch null;
    if (cache_opt) |*cf| {
        if (fp_opt) |fp| {
            if (cf.fingerprint.len > 0 and std.mem.eql(u8, cf.fingerprint, fp)) {
                pkgs = cf.packages;
                base_found = cf.base_found;
                from_cache = true;
            } else {
                cf.deinit(alloc);
                cache_opt = null;
            }
        } else {
            cf.deinit(alloc);
            cache_opt = null;
        }
    }

    var scan_opt: ?dnf.ScanResult = null;
    if (!from_cache) {
        const res = try dnf.buildPackages(alloc, io, false);
        scan_opt = res;
        pkgs = res.packages;
        base_found = res.base_found;
        if (fp_opt) |fp| {
            dnf.saveCache(alloc, io, fp, base_found, pkgs) catch {};
        }
    }
    defer {
        if (cache_opt) |*cf| cf.deinit(alloc);
        if (scan_opt) |*sr| sr.deinit(alloc);
    }

    var visible: std.ArrayList(dnf.Package) = .empty;
    defer visible.deinit(alloc);

    const sort_desc = (opts.sort_mode == .date or opts.sort_mode == .size);
    _ = try dnf.filterAndSort(
        alloc,
        &visible,
        pkgs,
        .{ .all_user = opts.all_user },
        opts.kind,
        "",
        opts.sort_mode,
        sort_desc,
    );

    var sz_buf: [24]u8 = undefined;
    var dt_buf: [24]u8 = undefined;
    for (visible.items) |p| {
        const sz = format.humanSize(p.size, &sz_buf);
        const dt = format.fmtDate(p.install_time, &dt_buf);
        try out.print("{s}\t{s}\t", .{ p.kindLabel(), p.name });
        for (p.commands, 0..) |cmd, idx| {
            if (idx > 0) try out.writeByte(',');
            try out.writeAll(cmd);
        }
        try out.print("\t{s}\t{s}\t{s}\n", .{ sz, dt, p.summary });
    }
    try out.flush();

    try err_out.print("{d} shown · {d} user packages · base={any} · cache={any}\n", .{
        visible.items.len,
        pkgs.len,
        base_found,
        from_cache,
    });
    try err_out.flush();
}
