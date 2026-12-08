const std = @import("std");
const Allocator = std.mem.Allocator;
const dnf = @import("dnf");
const term = @import("term");
const layout = @import("layout.zig");
const theme = @import("theme.zig");

pub const Pane = enum {
    list,
    details,
};

pub const Action = union(enum) {
    none,
    quit,
    start_scan: struct {
        gen: u64,
        with_repos: bool,
    },
    load_repos: struct {
        gen: u64,
    },
    load_deps: struct {
        gen: u64,
        pkg: dnf.Package,
    },
    copy_name: struct {
        name: []const u8,
    },
};

pub const AsyncEvent = union(enum) {
    scan_done: struct {
        gen: u64,
        result: ?dnf.ScanResult,
        cached: bool,
        fp: []const u8,
        err: ?[]const u8,
    },
    repos_done: struct {
        gen: u64,
        repos: ?dnf.RepoMap,
        err: ?[]const u8,
    },
    deps_done: struct {
        gen: u64,
        key: []const u8,
        result: dnf.DependencyResult,
    },
    copy_done: struct {
        name: []const u8,
        err: ?[]const u8,
    },
};

pub const State = struct {
    alloc: Allocator,
    all: []dnf.Package = &.{},
    owns_all: bool = false,
    visible: std.ArrayList(dnf.Package) = .empty,
    counts: [dnf.kind_count]usize = .{ 0, 0, 0, 0 },

    lay: layout.Layout,
    focused: Pane = .list,
    icons: bool = true,
    no_color: bool = false,
    theme_idx: usize = 0,

    cursor: usize = 0,
    offset: usize = 0,

    query: std.ArrayList(u8) = .empty,
    searching: bool = false,
    help: bool = false,

    filters: dnf.Filters = .{},
    sort_mode: dnf.SortMode = .date,
    sort_desc: bool = true,
    kind: dnf.KindFilter = .all,

    loading: bool = false,
    repo_source: bool = false,
    repo_loading: bool = false,
    repo_loaded: bool = false,
    repo_failed: bool = false,
    base_found: bool = false,
    fp: []u8 = &.{},
    err_msg: ?[]u8 = null,
    notice: ?[]u8 = null,
    notice_ticks: u8 = 0,
    spin: usize = 0,

    deps_mode: dnf.DependencyMode = .none,
    deps_offset: usize = 0,
    deps_loading_key: ?[]u8 = null,
    deps_map: std.StringHashMapUnmanaged(dnf.DependencyResult) = .empty,

    scan_gen: u64 = 1,
    deps_gen: u64 = 1,
    now_secs: i64 = 0,

    pub fn init(alloc: Allocator, icons: bool, no_color: bool) State {
        return .{
            .alloc = alloc,
            .lay = layout.Layout.compute(100, 30, 0),
            .icons = icons,
            .no_color = no_color,
        };
    }

    pub fn deinit(self: *State) void {
        if (self.owns_all and self.all.len > 0) {
            dnf.freePackages(self.alloc, self.all);
        }
        self.visible.deinit(self.alloc);
        self.query.deinit(self.alloc);
        if (self.fp.len > 0) self.alloc.free(self.fp);
        if (self.err_msg) |e| self.alloc.free(e);
        if (self.notice) |n| self.alloc.free(n);
        if (self.deps_loading_key) |k| self.alloc.free(k);

        var it = self.deps_map.iterator();
        while (it.next()) |entry| {
            self.alloc.free(entry.key_ptr.*);
            entry.value_ptr.deinit(self.alloc);
        }
        self.deps_map.deinit(self.alloc);
    }

    pub fn palette(self: *const State) theme.Palette {
        return theme.palettes[self.theme_idx % theme.palettes.len];
    }

    pub fn resize(self: *State, w: usize, h: usize) void {
        self.lay = layout.Layout.compute(w, h, 0);
        self.clampScroll();
    }

    pub fn selected(self: *const State) ?dnf.Package {
        if (self.cursor < self.visible.items.len) {
            return self.visible.items[self.cursor];
        }
        return null;
    }

    pub fn setNotice(self: *State, text: []const u8) void {
        if (self.notice) |old| self.alloc.free(old);
        self.notice = self.alloc.dupe(u8, text) catch null;
        self.notice_ticks = 20; // ~2s at 100ms tick
    }

    pub fn clearDepsCache(self: *State) void {
        var it = self.deps_map.iterator();
        while (it.next()) |entry| {
            self.alloc.free(entry.key_ptr.*);
            entry.value_ptr.deinit(self.alloc);
        }
        self.deps_map.clearRetainingCapacity();
        if (self.deps_loading_key) |k| {
            self.alloc.free(k);
            self.deps_loading_key = null;
        }
        self.deps_offset = 0;
    }

    pub fn rebuildRows(self: *State) void {
        var prev_name: ?[]const u8 = null;
        var prev_arch: ?[]const u8 = null;
        if (self.selected()) |p| {
            prev_name = p.name;
            prev_arch = p.arch;
        }

        const counts = dnf.filterAndSort(
            self.alloc,
            &self.visible,
            self.all,
            self.filters,
            self.kind,
            self.query.items,
            self.sort_mode,
            self.sort_desc,
        ) catch return;
        self.counts = counts;

        self.cursor = 0;
        self.offset = 0;
        if (prev_name) |pn| {
            for (self.visible.items, 0..) |p, idx| {
                if (std.mem.eql(u8, p.name, pn) and std.mem.eql(u8, p.arch, prev_arch.?)) {
                    self.cursor = idx;
                    break;
                }
            }
        }
        self.clampScroll();
    }

    pub fn clampScroll(self: *State) void {
        const n = self.visible.items.len;
        if (n == 0) {
            self.cursor = 0;
            self.offset = 0;
            return;
        }
        if (self.cursor >= n) {
            self.cursor = n - 1;
        }
        const body = @max(@as(usize, 1), self.lay.list_body_h);
        if (self.cursor < self.offset) {
            self.offset = self.cursor;
        }
        if (self.cursor >= self.offset + body) {
            self.offset = self.cursor - body + 1;
        }
        const max_off = if (n > body) n - body else 0;
        if (self.offset > max_off) {
            self.offset = max_off;
        }
    }

    pub fn moveCursor(self: *State, delta: isize) void {
        const n = self.visible.items.len;
        if (n == 0) return;
        const cur: isize = @intCast(self.cursor);
        const max_idx: isize = @intCast(n - 1);
        const next = std.math.clamp(cur + delta, 0, max_idx);
        const new_idx: usize = @intCast(next);
        if (new_idx != self.cursor) {
            self.cursor = new_idx;
            self.deps_offset = 0;
        }
        self.clampScroll();
    }

    pub fn moveDeps(self: *State, delta: isize) void {
        const p = self.selected() orelse return;
        const key_str = p.key(self.alloc) catch return;
        defer self.alloc.free(key_str);

        const res = self.deps_map.get(key_str) orelse return;
        const total = res.lineCount(self.deps_mode);
        const page = @max(@as(usize, 1), if (self.lay.det_body_h > 8) self.lay.det_body_h - 8 else 4);
        const max_off: isize = @intCast(if (total > page) total - page else 0);
        const cur: isize = @intCast(self.deps_offset);
        self.deps_offset = @intCast(std.math.clamp(cur + delta, 0, max_off));
    }

    pub fn tick(self: *State) void {
        if (self.loading or self.repo_loading or self.deps_loading_key != null) {
            self.spin = (self.spin + 1) % theme.spinner_frames.len;
        }
        if (self.notice_ticks > 0) {
            self.notice_ticks -= 1;
            if (self.notice_ticks == 0) {
                if (self.notice) |n| self.alloc.free(n);
                self.notice = null;
            }
        }
    }

    pub fn handleEvent(self: *State, ev: term.Event) Action {
        switch (ev) {
            .resize => return .none,
            .key => |k| return self.handleKey(k),
            .mouse => |m| return self.handleMouse(m),
        }
    }

    fn handleKey(self: *State, key: term.Key) Action {
        if (self.help) {
            switch (key) {
                .ctrl_c => return .quit,
                .char => |cp| if (cp == 'q') return .quit else {
                    self.help = false;
                    return .none;
                },
                else => {
                    self.help = false;
                    return .none;
                },
            }
        }

        if (self.searching) {
            return self.handleSearchKey(key);
        }

        switch (key) {
            .ctrl_c => return .quit,
            .up => self.scrollFocused(-1),
            .down => self.scrollFocused(1),
            .ctrl_u => self.scrollFocused(-@as(isize, @intCast(@max(@as(usize, 1), self.lay.list_body_h / 2)))),
            .ctrl_d => self.scrollFocused(@intCast(@max(@as(usize, 1), self.lay.list_body_h / 2))),
            .page_up, .ctrl_b => self.scrollFocused(-@as(isize, @intCast(@max(@as(usize, 1), self.lay.list_body_h)))),
            .page_down, .ctrl_f => self.scrollFocused(@intCast(@max(@as(usize, 1), self.lay.list_body_h))),
            .home => self.jumpFocused(false),
            .end => self.jumpFocused(true),
            .tab, .right => {
                self.kind = self.kind.next(1);
                self.rebuildRows();
            },
            .shift_tab, .left => {
                self.kind = self.kind.next(-1);
                self.rebuildRows();
            },
            .esc => {
                if (self.query.items.len > 0) {
                    self.query.clearRetainingCapacity();
                    self.rebuildRows();
                } else if (self.focused == .details) {
                    self.focused = .list;
                }
            },
            .char => |cp| switch (cp) {
                'q' => return .quit,
                '?' => self.help = true,
                '/' => {
                    self.searching = true;
                    self.query.clearRetainingCapacity();
                    self.rebuildRows();
                },
                'k' => self.scrollFocused(-1),
                'j' => self.scrollFocused(1),
                'g' => self.jumpFocused(false),
                'G' => self.jumpFocused(true),
                'h' => {
                    self.kind = self.kind.next(-1);
                    self.rebuildRows();
                },
                'l' => {
                    self.kind = self.kind.next(1);
                    self.rebuildRows();
                },
                '1' => {
                    self.kind = .all;
                    self.rebuildRows();
                },
                '2' => {
                    self.kind = .app;
                    self.rebuildRows();
                },
                '3' => {
                    self.kind = .cli;
                    self.rebuildRows();
                },
                '4' => {
                    self.kind = .pkg;
                    self.rebuildRows();
                },
                'a' => {
                    self.filters.all_user = !self.filters.all_user;
                    self.rebuildRows();
                },
                'b' => {
                    self.filters.include_base = !self.filters.include_base;
                    self.rebuildRows();
                },
                'v' => {
                    self.filters.show_dev = !self.filters.show_dev;
                    self.rebuildRows();
                },
                's' => {
                    self.sort_mode = self.sort_mode.next();
                    self.sort_desc = (self.sort_mode == .date or self.sort_mode == .size);
                    self.rebuildRows();
                },
                'S' => {
                    self.sort_desc = !self.sort_desc;
                    self.rebuildRows();
                },
                'i' => self.icons = !self.icons,
                't' => {
                    self.theme_idx = (self.theme_idx + 1) % theme.palettes.len;
                    self.setNotice(self.palette().name);
                },
                'd' => return self.cycleDeps(),
                'y' => {
                    if (self.selected()) |p| {
                        return .{ .copy_name = .{ .name = p.name } };
                    }
                    self.setNotice("nothing selected");
                },
                'r' => {
                    self.scan_gen +%= 1;
                    self.loading = true;
                    if (self.err_msg) |e| {
                        self.alloc.free(e);
                        self.err_msg = null;
                    }
                    self.setNotice("refreshing...");
                    return .{ .start_scan = .{ .gen = self.scan_gen, .with_repos = self.repo_source } };
                },
                'R' => {
                    self.repo_source = true;
                    if (!self.repo_loaded and !self.repo_loading) {
                        self.repo_loading = true;
                        self.repo_failed = false;
                        return .{ .load_repos = .{ .gen = self.scan_gen } };
                    }
                },
                else => {},
            },
            else => {},
        }
        return .none;
    }

    fn handleSearchKey(self: *State, key: term.Key) Action {
        switch (key) {
            .ctrl_c => return .quit,
            .enter => self.searching = false,
            .esc => {
                self.searching = false;
                self.query.clearRetainingCapacity();
                self.rebuildRows();
            },
            .backspace => {
                popUtf8(&self.query);
                self.rebuildRows();
            },
            .char => |cp| {
                if (cp >= 0x20 and cp != 0x7f) {
                    var utf8_buf: [4]u8 = undefined;
                    if (std.unicode.utf8Encode(cp, &utf8_buf)) |len| {
                        self.query.appendSlice(self.alloc, utf8_buf[0..len]) catch {};
                        self.rebuildRows();
                    } else |_| {}
                }
            },
            else => {},
        }
        return .none;
    }

    fn handleMouse(self: *State, m: term.MouseEvent) Action {
        if (self.help or self.searching) return .none;

        if (m.button == .wheel_up or m.button == .wheel_down) {
            const delta: isize = if (m.button == .wheel_up) -1 else 1;
            if (self.lay.isInDetailsPane(m.x, m.y) and self.deps_mode != .none) {
                self.moveDeps(delta);
            } else {
                self.moveCursor(delta);
            }
            return .none;
        }

        if (m.action != .press or m.button != .left) return .none;

        if (self.lay.hitTestListRow(m.x, m.y)) |row| {
            self.focused = .list;
            const target = self.offset + row;
            if (target < self.visible.items.len and target != self.cursor) {
                self.cursor = target;
                self.deps_offset = 0;
                self.clampScroll();
            }
            return .none;
        }

        if (self.lay.isInDetailsPane(m.x, m.y)) {
            self.focused = .details;
            return self.cycleDeps();
        }
        return .none;
    }

    fn scrollFocused(self: *State, delta: isize) void {
        if (self.focused == .details and self.deps_mode != .none) {
            self.moveDeps(delta);
        } else {
            self.moveCursor(delta);
        }
    }

    fn jumpFocused(self: *State, end: bool) void {
        if (self.focused == .details and self.deps_mode != .none) {
            if (!end) {
                self.deps_offset = 0;
            } else {
                self.moveDeps(100000);
            }
            return;
        }
        if (self.visible.items.len == 0) return;
        self.cursor = if (end) self.visible.items.len - 1 else 0;
        self.deps_offset = 0;
        self.clampScroll();
    }

    pub fn cycleDeps(self: *State) Action {
        const p = self.selected() orelse return .none;
        self.deps_mode = self.deps_mode.next();
        self.deps_offset = 0;
        if (self.deps_mode == .none) return .none;

        const key_str = p.key(self.alloc) catch return .none;
        if (self.deps_map.contains(key_str)) {
            self.alloc.free(key_str);
            return .none;
        }
        if (self.deps_loading_key) |lk| {
            if (std.mem.eql(u8, lk, key_str)) {
                self.alloc.free(key_str);
                return .none;
            }
            self.alloc.free(lk);
        }
        self.deps_loading_key = key_str;
        self.deps_gen +%= 1;
        return .{ .load_deps = .{ .gen = self.deps_gen, .pkg = p } };
    }

    pub fn applyAsync(self: *State, msg: AsyncEvent) Action {
        switch (msg) {
            .scan_done => |s| {
                if (s.gen != self.scan_gen) {
                    if (s.result) |res_const| {
                        var res = res_const;
                        res.deinit(self.alloc);
                    }
                    if (s.fp.len > 0) self.alloc.free(s.fp);
                    if (s.err) |e| self.alloc.free(e);
                    return .none;
                }
                self.loading = false;
                if (s.err) |e| {
                    if (self.err_msg) |old| self.alloc.free(old);
                    self.err_msg = self.alloc.dupe(u8, e) catch null;
                    self.alloc.free(e);
                    if (s.fp.len > 0) self.alloc.free(s.fp);
                    return .none;
                }
                if (s.cached) {
                    if (s.fp.len > 0) self.alloc.free(s.fp);
                    if (self.repo_source and !self.repo_loaded and !self.repo_loading) {
                        self.repo_loading = true;
                        return .{ .load_repos = .{ .gen = self.scan_gen } };
                    }
                    return .none;
                }
                if (s.result) |res| {
                    if (self.owns_all and self.all.len > 0) {
                        dnf.freePackages(self.alloc, self.all);
                    }
                    self.all = res.packages;
                    self.owns_all = true;
                    self.base_found = res.base_found;
                    self.repo_loaded = res.with_repos;
                    self.repo_loading = false;
                    self.repo_failed = false;
                    if (self.fp.len > 0) self.alloc.free(self.fp);
                    self.fp = self.alloc.dupe(u8, s.fp) catch &.{};
                    if (s.fp.len > 0) self.alloc.free(s.fp);
                    self.clearDepsCache();
                    self.rebuildRows();
                    if (self.repo_source and !res.with_repos) {
                        self.repo_loading = true;
                        return .{ .load_repos = .{ .gen = self.scan_gen } };
                    }
                } else {
                    if (s.fp.len > 0) self.alloc.free(s.fp);
                }
                return .none;
            },
            .repos_done => |r| {
                if (r.gen != self.scan_gen or !self.repo_source) {
                    if (r.repos) |repos_const| {
                        var repos = repos_const;
                        repos.deinit(self.alloc);
                    }
                    if (r.err) |e| self.alloc.free(e);
                    return .none;
                }
                self.repo_loading = false;
                if (r.err) |e| {
                    self.alloc.free(e);
                    self.repo_loaded = false;
                    self.repo_failed = true;
                    self.setNotice("repo lookup failed");
                    return .none;
                }
                if (r.repos) |repos_const| {
                    var repos = repos_const;
                    defer repos.deinit(self.alloc);
                    self.repo_failed = false;
                    self.repo_loaded = true;
                    for (self.all) |*p| {
                        const rk = p.repoKey(self.alloc) catch continue;
                        defer self.alloc.free(rk);
                        if (repos.get(rk)) |repo_name| {
                            if (p.repo.len > 0 and self.owns_all) {
                                self.alloc.free(p.repo);
                            }
                            p.repo = self.alloc.dupe(u8, repo_name) catch p.repo;
                        }
                    }
                    self.rebuildRows();
                }
                return .none;
            },
            .deps_done => |d| {
                defer self.alloc.free(d.key);
                var res = d.result;
                if (d.gen != self.deps_gen) {
                    res.deinit(self.alloc);
                    return .none;
                }
                if (self.deps_loading_key) |lk| {
                    if (std.mem.eql(u8, lk, d.key)) {
                        self.alloc.free(lk);
                        self.deps_loading_key = null;
                    }
                }
                const key_copy = self.alloc.dupe(u8, d.key) catch {
                    res.deinit(self.alloc);
                    return .none;
                };
                if (self.deps_map.fetchRemove(key_copy)) |old| {
                    self.alloc.free(old.key);
                    var old_val = old.value;
                    old_val.deinit(self.alloc);
                }
                self.deps_map.put(self.alloc, key_copy, res) catch {
                    self.alloc.free(key_copy);
                    res.deinit(self.alloc);
                };
                return .none;
            },
            .copy_done => |c| {
                defer self.alloc.free(c.name);
                if (c.err) |e| {
                    defer self.alloc.free(e);
                    self.setNotice("copy failed");
                } else {
                    var buf: [128]u8 = undefined;
                    const msg_txt = std.fmt.bufPrint(&buf, "copied {s}", .{c.name}) catch "copied";
                    self.setNotice(msg_txt);
                }
                return .none;
            },
        }
    }
};

fn popUtf8(list: *std.ArrayList(u8)) void {
    if (list.items.len == 0) return;
    var i = list.items.len - 1;
    while (i > 0 and (list.items[i] & 0b1100_0000) == 0b1000_0000) : (i -= 1) {}
    list.items.len = i;
}

fn samplePackages() [3]dnf.Package {
    return .{
        .{
            .name = "firefox",
            .arch = "x86_64",
            .evr = "130.0-1.fc41",
            .summary = "Mozilla Firefox Web browser",
            .url = "https://www.mozilla.org",
            .size = 250_000_000,
            .install_time = 1704067200,
            .reason = "user",
            .has_desktop = true,
        },
        .{
            .name = "ripgrep",
            .arch = "x86_64",
            .evr = "14.1.0-1.fc41",
            .summary = "Line oriented search tool",
            .url = "https://github.com/BurntSushi/ripgrep",
            .size = 5_000_000,
            .install_time = 1704153600,
            .reason = "user",
            .commands = &.{"rg"},
        },
        .{
            .name = "zlib",
            .arch = "x86_64",
            .evr = "1.3.1-1.fc41",
            .summary = "Compression library",
            .url = "https://zlib.net",
            .size = 200_000,
            .install_time = 1703980800,
            .reason = "user",
        },
    };
}

test "State navigation, kind tabs, filters, sort, and search" {
    var st = State.init(std.testing.allocator, true, false);
    defer st.deinit();

    var pkgs = samplePackages();
    st.all = &pkgs;
    st.rebuildRows();
    // Default Filters.allows hides plain pkg ("zlib") until all_user ('a') is toggled
    try std.testing.expectEqual(@as(usize, 2), st.visible.items.len);

    _ = st.handleEvent(.{ .key = .{ .char = 'a' } });
    try std.testing.expect(st.filters.all_user);
    try std.testing.expectEqual(@as(usize, 3), st.visible.items.len);

    // Default sort is date desc -> ripgrep (1704153600) is first
    try std.testing.expectEqualStrings("ripgrep", st.selected().?.name);

    _ = st.handleEvent(.{ .key = .{ .char = 'j' } });
    try std.testing.expectEqualStrings("firefox", st.selected().?.name);

    // Kind tab '3' -> CLI
    _ = st.handleEvent(.{ .key = .{ .char = '3' } });
    try std.testing.expectEqual(dnf.KindFilter.cli, st.kind);
    try std.testing.expectEqual(@as(usize, 1), st.visible.items.len);
    try std.testing.expectEqualStrings("ripgrep", st.selected().?.name);

    // Back to All via '1'
    _ = st.handleEvent(.{ .key = .{ .char = '1' } });
    try std.testing.expectEqual(@as(usize, 3), st.visible.items.len);

    // Search '/' -> "fir" -> Enter keeps query
    _ = st.handleEvent(.{ .key = .{ .char = '/' } });
    try std.testing.expect(st.searching);
    _ = st.handleEvent(.{ .key = .{ .char = 'f' } });
    _ = st.handleEvent(.{ .key = .{ .char = 'i' } });
    _ = st.handleEvent(.{ .key = .{ .char = 'r' } });
    _ = st.handleEvent(.{ .key = .enter });
    try std.testing.expect(!st.searching);
    try std.testing.expectEqual(@as(usize, 1), st.visible.items.len);
    try std.testing.expectEqualStrings("firefox", st.selected().?.name);

    // Esc clears query
    _ = st.handleEvent(.{ .key = .esc });
    try std.testing.expectEqual(@as(usize, 3), st.visible.items.len);

    // Sort toggle 's' -> name asc
    _ = st.handleEvent(.{ .key = .{ .char = 's' } });
    try std.testing.expectEqual(dnf.SortMode.name, st.sort_mode);
    try std.testing.expect(!st.sort_desc);
    try std.testing.expectEqualStrings("firefox", st.visible.items[0].name);
}

test "State deps cycling, copy action, icons toggle, and help modal" {
    var st = State.init(std.testing.allocator, true, false);
    defer st.deinit();

    var pkgs = samplePackages();
    st.all = &pkgs;
    st.rebuildRows();

    // 'd' cycles to requires and requests load_deps
    const act1 = st.handleEvent(.{ .key = .{ .char = 'd' } });
    try std.testing.expectEqual(dnf.DependencyMode.requires, st.deps_mode);
    try std.testing.expect(act1 == .load_deps);

    // 'y' emits copy_name
    const act_y = st.handleEvent(.{ .key = .{ .char = 'y' } });
    try std.testing.expect(act_y == .copy_name);
    try std.testing.expectEqualStrings("ripgrep", act_y.copy_name.name);

    // 'i' toggles icons
    _ = st.handleEvent(.{ .key = .{ .char = 'i' } });
    try std.testing.expect(!st.icons);

    // '?' opens help, Esc closes
    _ = st.handleEvent(.{ .key = .{ .char = '?' } });
    try std.testing.expect(st.help);
    _ = st.handleEvent(.{ .key = .esc });
    try std.testing.expect(!st.help);
}

test "State drops stale async results via generation guards" {
    var st = State.init(std.testing.allocator, true, false);
    defer st.deinit();

    const act_r = st.handleEvent(.{ .key = .{ .char = 'r' } });
    try std.testing.expect(act_r == .start_scan);
    try std.testing.expectEqual(@as(u64, 2), st.scan_gen);
    try std.testing.expect(st.loading);

    // Stale scan_done with gen=1 should be ignored
    const stale_fp = try std.testing.allocator.dupe(u8, "old");
    _ = st.applyAsync(.{ .scan_done = .{
        .gen = 1,
        .result = .{ .packages = &.{}, .base_found = false, .with_repos = false },
        .cached = false,
        .fp = stale_fp,
        .err = null,
    } });
    try std.testing.expect(st.loading);

    // Stale deps_done with gen=0 should be ignored
    const stale_key = try std.testing.allocator.dupe(u8, "ripgrep.x86_64");
    _ = st.applyAsync(.{ .deps_done = .{
        .gen = 0,
        .key = stale_key,
        .result = .{},
    } });
    try std.testing.expectEqual(@as(usize, 0), st.deps_map.count());
}

