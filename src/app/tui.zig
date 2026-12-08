const std = @import("std");
const Allocator = std.mem.Allocator;
const dnf = @import("dnf");
const term = @import("term");
const state_mod = @import("state.zig");
const State = state_mod.State;
const Action = state_mod.Action;
const AsyncEvent = state_mod.AsyncEvent;
const render = @import("render.zig");

const EventQueue = struct {
    mutex: std.Io.Mutex = .init,
    items: std.ArrayList(AsyncEvent) = .empty,

    fn deinit(self: *EventQueue, alloc: Allocator) void {
        self.items.deinit(alloc);
    }

    fn push(self: *EventQueue, alloc: Allocator, io: std.Io, ev: AsyncEvent) void {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        self.items.append(alloc, ev) catch {};
    }

    fn drain(self: *EventQueue, alloc: Allocator, io: std.Io, out: *std.ArrayList(AsyncEvent)) void {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        if (self.items.items.len == 0) return;
        out.appendSlice(alloc, self.items.items) catch {};
        self.items.clearRetainingCapacity();
    }
};

pub const TuiOptions = struct {
    icons: bool = true,
    kind: dnf.KindFilter = .all,
    sort_mode: dnf.SortMode = .date,
    all_user: bool = false,
};

pub fn runTui(
    alloc: Allocator,
    io: std.Io,
    environ: *const std.process.Environ.Map,
    opts: TuiOptions,
) !void {
    const no_color = blk: {
        if (environ.get("NO_COLOR")) |v| {
            break :blk v.len > 0;
        }
        break :blk false;
    };

    var terminal = try term.Terminal.open();
    defer terminal.deinit();

    var st = State.init(alloc, opts.icons, no_color);
    defer st.deinit();

    st.kind = opts.kind;
    st.sort_mode = opts.sort_mode;
    st.sort_desc = (opts.sort_mode == .date or opts.sort_mode == .size);
    st.filters.all_user = opts.all_user;
    st.now_secs = currentEpochSecs();

    const ws = terminal.getWinsize();
    st.resize(ws.cols, ws.rows);

    // Load cache immediately for instant first frame
    if (dnf.readCache(alloc, io)) |cf| {
        if (cf.fingerprint.len > 0) {
            st.all = cf.packages;
            st.owns_all = true;
            st.base_found = cf.base_found;
            st.fp = alloc.dupe(u8, cf.fingerprint) catch &.{};
            st.loading = false;
            st.rebuildRows();
        } else {
            var mut_cf = cf;
            mut_cf.deinit(alloc);
            st.loading = true;
        }
    } else |_| {
        st.loading = true;
    }

    var queue = EventQueue{};
    defer queue.deinit(alloc);

    var drained: std.ArrayList(AsyncEvent) = .empty;
    defer drained.deinit(alloc);

    const has_wayland = environ.get("WAYLAND_DISPLAY") != null;
    const has_x11 = environ.get("DISPLAY") != null;

    // Kick off initial background fingerprint/scan check
    spawnScan(alloc, io, &queue, st.scan_gen, st.fp, st.all.len > 0, st.repo_source);

    var fb = term.FrameBuf.init(alloc);
    defer fb.deinit();

    var last_frame: std.ArrayList(u8) = .empty;
    defer last_frame.deinit(alloc);

    var input_buf: std.ArrayList(u8) = .empty;
    defer input_buf.deinit(alloc);

    var read_tmp: [256]u8 = undefined;

    while (true) {
        // Render if changed
        try render.renderFrame(&fb, &st);
        if (!std.mem.eql(u8, fb.items(), last_frame.items)) {
            try terminal.writeAll(fb.items());
            last_frame.clearRetainingCapacity();
            try last_frame.appendSlice(alloc, fb.items());
        }

        // Poll stdin / SIGWINCH
        const n = try terminal.pollRead(&read_tmp, 80);
        if (n > 0) {
            try input_buf.appendSlice(alloc, read_tmp[0..n]);
        }

        if (term.Terminal.consumeResize()) {
            const new_ws = terminal.getWinsize();
            st.resize(new_ws.cols, new_ws.rows);
        }

        // Drain async events
        queue.drain(alloc, io, &drained);
        for (drained.items) |ev| {
            const act = st.applyAsync(ev);
            dispatchAction(alloc, io, &queue, &st, act, has_wayland, has_x11);
        }
        drained.clearRetainingCapacity();

        // Parse input events
        var should_quit = false;
        const flush_esc = (n == 0 and input_buf.items.len > 0);
        var pos: usize = 0;
        while (pos < input_buf.items.len) {
            const parsed = term.input.parseNext(input_buf.items[pos..], flush_esc) orelse break;
            pos += parsed.consumed;
            const act = st.handleEvent(parsed.event);
            if (act == .quit) {
                should_quit = true;
                break;
            }
            dispatchAction(alloc, io, &queue, &st, act, has_wayland, has_x11);
        }
        if (pos > 0) {
            const rem = input_buf.items.len - pos;
            if (rem > 0) {
                std.mem.copyForwards(u8, input_buf.items[0..rem], input_buf.items[pos..]);
            }
            input_buf.items.len = rem;
        }
        if (should_quit) break;

        st.now_secs = currentEpochSecs();
        st.tick();
    }
}

fn dispatchAction(
    alloc: Allocator,
    io: std.Io,
    queue: *EventQueue,
    st: *const State,
    act: Action,
    has_wayland: bool,
    has_x11: bool,
) void {
    switch (act) {
        .none, .quit => {},
        .start_scan => |s| {
            spawnScan(alloc, io, queue, s.gen, st.fp, false, s.with_repos);
        },
        .load_repos => |r| {
            spawnRepos(alloc, io, queue, r.gen);
        },
        .load_deps => |d| {
            spawnDeps(alloc, io, queue, d.gen, d.pkg);
        },
        .copy_name => |c| {
            spawnCopy(alloc, io, queue, c.name, has_wayland, has_x11);
        },
    }
}

fn spawnScan(
    alloc: Allocator,
    io: std.Io,
    queue: *EventQueue,
    gen: u64,
    cached_fp: []const u8,
    has_cached: bool,
    with_repos: bool,
) void {
    const fp_copy = alloc.dupe(u8, cached_fp) catch return;
    const Ctx = struct {
        alloc: Allocator,
        io: std.Io,
        queue: *EventQueue,
        gen: u64,
        cached_fp: []u8,
        has_cached: bool,
        with_repos: bool,
    };
    const ctx = alloc.create(Ctx) catch {
        alloc.free(fp_copy);
        return;
    };
    ctx.* = .{
        .alloc = alloc,
        .io = io,
        .queue = queue,
        .gen = gen,
        .cached_fp = fp_copy,
        .has_cached = has_cached,
        .with_repos = with_repos,
    };

    const t = std.Thread.spawn(.{}, struct {
        fn run(c: *Ctx) void {
            defer c.alloc.destroy(c);
            defer c.alloc.free(c.cached_fp);

            const fp_now = dnf.fingerprint(c.alloc, c.io) catch null;
            if (c.has_cached and fp_now != null and std.mem.eql(u8, fp_now.?, c.cached_fp)) {
                c.queue.push(c.alloc, c.io, .{ .scan_done = .{
                    .gen = c.gen,
                    .result = null,
                    .cached = true,
                    .fp = fp_now.?,
                    .err = null,
                } });
                return;
            }

            const res = dnf.buildPackages(c.alloc, c.io, c.with_repos) catch |err| {
                if (fp_now) |f| c.alloc.free(f);
                const msg = c.alloc.dupe(u8, @errorName(err)) catch &.{};
                c.queue.push(c.alloc, c.io, .{ .scan_done = .{
                    .gen = c.gen,
                    .result = null,
                    .cached = false,
                    .fp = &.{},
                    .err = msg,
                } });
                return;
            };

            if (fp_now) |f| {
                dnf.saveCache(c.alloc, c.io, f, res.base_found, res.packages) catch {};
            }
            c.queue.push(c.alloc, c.io, .{ .scan_done = .{
                .gen = c.gen,
                .result = res,
                .cached = false,
                .fp = fp_now orelse &.{},
                .err = null,
            } });
        }
    }.run, .{ctx}) catch {
        alloc.free(fp_copy);
        alloc.destroy(ctx);
        return;
    };
    t.detach();
}

fn spawnRepos(alloc: Allocator, io: std.Io, queue: *EventQueue, gen: u64) void {
    const Ctx = struct {
        alloc: Allocator,
        io: std.Io,
        queue: *EventQueue,
        gen: u64,
    };
    const ctx = alloc.create(Ctx) catch return;
    ctx.* = .{ .alloc = alloc, .io = io, .queue = queue, .gen = gen };

    const t = std.Thread.spawn(.{}, struct {
        fn run(c: *Ctx) void {
            defer c.alloc.destroy(c);
            const repos = dnf.loadInstalledRepos(c.alloc, c.io) catch |err| {
                const msg = c.alloc.dupe(u8, @errorName(err)) catch &.{};
                c.queue.push(c.alloc, c.io, .{ .repos_done = .{
                    .gen = c.gen,
                    .repos = null,
                    .err = msg,
                } });
                return;
            };
            c.queue.push(c.alloc, c.io, .{ .repos_done = .{
                .gen = c.gen,
                .repos = repos,
                .err = null,
            } });
        }
    }.run, .{ctx}) catch {
        alloc.destroy(ctx);
        return;
    };
    t.detach();
}

fn spawnDeps(alloc: Allocator, io: std.Io, queue: *EventQueue, gen: u64, pkg: dnf.Package) void {
    const key_copy = pkg.key(alloc) catch return;
    const name_copy = alloc.dupe(u8, pkg.name) catch {
        alloc.free(key_copy);
        return;
    };
    const arch_copy = alloc.dupe(u8, pkg.arch) catch {
        alloc.free(key_copy);
        alloc.free(name_copy);
        return;
    };
    const evr_copy = alloc.dupe(u8, pkg.evr) catch {
        alloc.free(key_copy);
        alloc.free(name_copy);
        alloc.free(arch_copy);
        return;
    };

    const Ctx = struct {
        alloc: Allocator,
        io: std.Io,
        queue: *EventQueue,
        gen: u64,
        key: []u8,
        name: []u8,
        arch: []u8,
        evr: []u8,
    };
    const ctx = alloc.create(Ctx) catch {
        alloc.free(key_copy);
        alloc.free(name_copy);
        alloc.free(arch_copy);
        alloc.free(evr_copy);
        return;
    };
    ctx.* = .{
        .alloc = alloc,
        .io = io,
        .queue = queue,
        .gen = gen,
        .key = key_copy,
        .name = name_copy,
        .arch = arch_copy,
        .evr = evr_copy,
    };

    const t = std.Thread.spawn(.{}, struct {
        fn run(c: *Ctx) void {
            defer c.alloc.destroy(c);
            defer c.alloc.free(c.name);
            defer c.alloc.free(c.arch);
            defer c.alloc.free(c.evr);

            const p = dnf.Package{
                .name = c.name,
                .arch = c.arch,
                .evr = c.evr,
                .summary = "",
                .url = "",
                .size = 0,
                .install_time = 0,
                .reason = "",
            };
            const res = dnf.loadDependencies(c.alloc, c.io, p);
            c.queue.push(c.alloc, c.io, .{ .deps_done = .{
                .gen = c.gen,
                .key = c.key,
                .result = res,
            } });
        }
    }.run, .{ctx}) catch {
        alloc.free(key_copy);
        alloc.free(name_copy);
        alloc.free(arch_copy);
        alloc.free(evr_copy);
        alloc.destroy(ctx);
        return;
    };
    t.detach();
}

fn spawnCopy(
    alloc: Allocator,
    io: std.Io,
    queue: *EventQueue,
    name: []const u8,
    has_wayland: bool,
    has_x11: bool,
) void {
    const name_copy = alloc.dupe(u8, name) catch return;
    const Ctx = struct {
        alloc: Allocator,
        io: std.Io,
        queue: *EventQueue,
        name: []u8,
        has_wayland: bool,
        has_x11: bool,
    };
    const ctx = alloc.create(Ctx) catch {
        alloc.free(name_copy);
        return;
    };
    ctx.* = .{
        .alloc = alloc,
        .io = io,
        .queue = queue,
        .name = name_copy,
        .has_wayland = has_wayland,
        .has_x11 = has_x11,
    };

    const t = std.Thread.spawn(.{}, struct {
        fn run(c: *Ctx) void {
            defer c.alloc.destroy(c);
            const ok = copyToClipboard(c.io, c.name, c.has_wayland, c.has_x11);
            const err_msg: ?[]const u8 = if (ok) null else (c.alloc.dupe(u8, "no clipboard tool") catch null);
            c.queue.push(c.alloc, c.io, .{ .copy_done = .{
                .name = c.name,
                .err = err_msg,
            } });
        }
    }.run, .{ctx}) catch {
        alloc.free(name_copy);
        alloc.destroy(ctx);
        return;
    };
    t.detach();
}

fn copyToClipboard(io: std.Io, text: []const u8, has_wayland: bool, has_x11: bool) bool {
    const wl = [_][]const u8{"wl-copy"};
    const xclip = [_][]const u8{ "xclip", "-selection", "clipboard" };
    const xsel = [_][]const u8{ "xsel", "--clipboard", "--input" };
    const pbcopy = [_][]const u8{"pbcopy"};

    if (has_wayland) {
        if (tryWriteChildStdin(io, &wl, text)) return true;
    }
    if (has_x11) {
        if (tryWriteChildStdin(io, &xclip, text)) return true;
        if (tryWriteChildStdin(io, &xsel, text)) return true;
    }
    if (!has_wayland) {
        if (tryWriteChildStdin(io, &wl, text)) return true;
    }
    return tryWriteChildStdin(io, &pbcopy, text);
}

fn tryWriteChildStdin(io: std.Io, argv: []const []const u8, text: []const u8) bool {
    var child = std.process.spawn(io, .{
        .argv = argv,
        .stdin = .pipe,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch return false;

    if (child.stdin) |*stdin_file| {
        var buf: [256]u8 = undefined;
        var fw: std.Io.File.Writer = .init(stdin_file.*, io, &buf);
        fw.interface.writeAll(text) catch {};
        fw.interface.flush() catch {};
        stdin_file.close(io);
        child.stdin = null;
    }
    const term_res = child.wait(io) catch return false;
    return switch (term_res) {
        .exited => |code| code == 0,
        else => false,
    };
}

fn currentEpochSecs() i64 {
    var ts: std.posix.timespec = undefined;
    if (std.posix.errno(std.posix.system.clock_gettime(.REALTIME, &ts)) == .SUCCESS) {
        return ts.sec;
    }
    return 0;
}
