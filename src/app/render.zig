const std = @import("std");
const dnf = @import("dnf");
const term = @import("term");
const FrameBuf = term.FrameBuf;
const Style = term.Style;
const ansi = term.ansi;

const state_mod = @import("state.zig");
const State = state_mod.State;
const layout_mod = @import("layout.zig");
const Layout = layout_mod.Layout;
const theme = @import("theme.zig");
const format = @import("format.zig");

pub fn renderFrame(fb: *FrameBuf, st: *const State) !void {
    fb.clearRetainingCapacity();
    try fb.append(ansi.sync_start);
    try fb.append("\x1b[H");

    const lay = st.lay;
    const pal = st.palette();
    const nc = st.no_color;

    // Row 0: Header bar (Badge + Kind tabs + Sort + Spinner)
    try renderHeaderRow(fb, st, lay, pal, nc);

    // Row 1: Search & Filter bar
    if (lay.search_row) {
        try fb.moveTo(2, 1);
        try renderSearchRow(fb, st, lay, pal, nc);
    }

    // Body: Split, Stack, or List
    switch (lay.mode) {
        .split => {
            try renderTablePane(fb, st, lay, pal, nc);
            try renderInspectorPane(fb, st, lay, pal, nc);
        },
        .stack => {
            try renderTablePane(fb, st, lay, pal, nc);
            try renderInspectorPane(fb, st, lay, pal, nc);
        },
        .list => {
            try renderTablePane(fb, st, lay, pal, nc);
            if (lay.strip) {
                try fb.moveTo(lay.body_y + lay.list_h + 1, 1);
                try renderDetailStrip(fb, st, lay, pal, nc);
            }
        },
    }

    // Footer bar
    try fb.moveTo(lay.footer_y + 1, 1);
    try renderFooter(fb, st, lay, pal, nc);

    // Centered Help Modal Overlay
    if (st.help) {
        try renderHelpModal(fb, lay, pal, nc);
    }

    try fb.append(ansi.reset_sgr);
    try fb.append(ansi.sync_end);
}

fn stStyle(fg: ?term.Color, bg: ?term.Color, bold: bool, dim: bool, nc: bool) Style {
    if (nc) return .{ .bold = bold, .dim = dim };
    return .{ .fg = fg, .bg = bg, .bold = bold, .dim = dim };
}

fn renderHeaderRow(fb: *FrameBuf, st: *const State, lay: Layout, pal: theme.Palette, nc: bool) !void {
    try fb.moveTo(1, 1);
    var used: usize = 0;

    // DNFscope badge
    const badge = " DNFscope ";
    try fb.writeStyled(stStyle(pal.crust, pal.accent, true, false, nc), badge);
    used += badge.len;

    try fb.writeStyled(stStyle(pal.text, pal.mantle, false, false, nc), " ");
    used += 1;

    // Kind tabs: All, Apps, CLI, Pkgs
    const kinds = [_]dnf.KindFilter{ .all, .app, .cli, .pkg };
    const labels = [_][]const u8{ "All", "Apps", "CLI", "Pkgs" };
    for (kinds, labels, 0..) |k, lbl, idx| {
        var tab_buf: [32]u8 = undefined;
        const tab_txt = std.fmt.bufPrint(&tab_buf, " {s} ({d}) ", .{ lbl, st.counts[idx] }) catch lbl;
        if (used + tab_txt.len + 2 > lay.term_w) break;

        const active = st.kind == k;
        const style = if (active)
            stStyle(pal.crust, pal.sapphire, true, false, nc)
        else
            stStyle(pal.subtext0, pal.surface0, false, false, nc);
        try fb.writeStyled(style, tab_txt);
        used += tab_txt.len;

        if (used + 1 <= lay.term_w) {
            try fb.writeStyled(stStyle(pal.text, pal.mantle, false, false, nc), " ");
            used += 1;
        }
    }

    // Right side: sort + spinner
    var right_buf: [64]u8 = undefined;
    const arrow: []const u8 = if (st.sort_desc) "↓" else "↑";
    const right_str = if (st.loading or st.repo_loading or st.deps_loading_key != null) blk: {
        const sp = theme.spinner_frames[st.spin % theme.spinner_frames.len];
        const what: []const u8 = if (st.loading) "scanning" else if (st.repo_loading) "repos" else "deps";
        break :blk std.fmt.bufPrint(&right_buf, "{s} {s}  sort:{s}{s} ", .{ sp, what, st.sort_mode.label(), arrow }) catch "";
    } else blk: {
        break :blk std.fmt.bufPrint(&right_buf, "sort:{s}{s} ", .{ st.sort_mode.label(), arrow }) catch "";
    };

    const right_w = ansi.displayWidth(right_str);
    if (used + right_w < lay.term_w) {
        const gap = lay.term_w - used - right_w;
        try fb.setStyle(stStyle(pal.subtext0, pal.mantle, false, false, nc));
        try fb.appendRepeat(" ", gap);
        const r_fg = if (st.loading or st.repo_loading) pal.peach else pal.subtext1;
        try fb.writeStyled(stStyle(r_fg, pal.mantle, false, false, nc), right_str);
    } else if (used < lay.term_w) {
        try fb.setStyle(stStyle(pal.subtext0, pal.mantle, false, false, nc));
        try fb.appendRepeat(" ", lay.term_w - used);
    }

    try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
}

fn renderSearchRow(fb: *FrameBuf, st: *const State, lay: Layout, pal: theme.Palette, nc: bool) !void {
    const bg = pal.base;
    var used: usize = 0;

    const glyph = theme.Icons.searchGlyph(st.icons);
    try fb.writeStyled(stStyle(if (st.searching) pal.accent else pal.overlay1, bg, st.searching, false, nc), " ");
    try fb.writeStyled(stStyle(if (st.searching) pal.accent else pal.overlay1, bg, st.searching, false, nc), glyph);
    try fb.writeStyled(stStyle(pal.text, bg, false, false, nc), " ");
    used += 2 + ansi.displayWidth(glyph);

    // Filter pills on right
    var pills_buf: [64]u8 = undefined;
    const pills = std.fmt.bufPrint(&pills_buf, "[a:{s}]{s}{s} [{s}] ", .{
        if (st.filters.all_user) "all" else "user",
        if (st.filters.include_base) " [b:base]" else "",
        if (st.filters.show_dev) " [v:dev]" else "",
        if (st.icons) "NF" else "ASCII",
    }) catch "";
    const pills_w = ansi.displayWidth(pills);

    const max_q_w = if (lay.term_w > used + pills_w + 2) lay.term_w - used - pills_w - 1 else 4;
    if (st.query.items.len > 0 or st.searching) {
        try fb.writeEllipsis(stStyle(pal.text, bg, false, false, nc), st.query.items, max_q_w);
        used += @min(max_q_w, ansi.displayWidth(st.query.items));
        if (st.searching and used < lay.term_w) {
            try fb.writeStyled(stStyle(pal.accent, bg, true, false, nc), "▏");
            used += 1;
        }
    } else {
        const ph = "press / to search packages...";
        try fb.writeEllipsis(stStyle(pal.overlay0, bg, false, true, nc), ph, max_q_w);
        used += @min(max_q_w, ansi.displayWidth(ph));
    }

    if (used + pills_w <= lay.term_w) {
        try fb.setStyle(stStyle(pal.subtext0, bg, false, false, nc));
        try fb.appendRepeat(" ", lay.term_w - used - pills_w);
        try fb.writeStyled(stStyle(pal.subtext0, bg, false, false, nc), pills);
    } else if (used < lay.term_w) {
        try fb.setStyle(stStyle(pal.subtext0, bg, false, false, nc));
        try fb.appendRepeat(" ", lay.term_w - used);
    }

    try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
}

fn renderTablePane(fb: *FrameBuf, st: *const State, lay: Layout, pal: theme.Palette, nc: bool) !void {
    const border_fg = if (st.focused == .list) pal.accent else pal.surface1;
    const border_st = stStyle(border_fg, pal.base, st.focused == .list, false, nc);
    const hdr_st = stStyle(pal.subtext1, pal.mantle, true, false, nc);
    const inner_w = lay.list_inner_w;

    // Top border
    try fb.moveTo(lay.list_y + 1, lay.list_x + 1);
    var title_buf: [64]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, " Packages ({d}/{d}) ", .{ st.visible.items.len, st.all.len }) catch " Packages ";
    try writeBoxTop(fb, border_st, stStyle(pal.accent, pal.base, true, false, nc), title, lay.list_w);
    if (lay.mode != .split) try fb.append(ansi.reset_sgr ++ ansi.clear_eol);

    // Column header row
    try fb.moveTo(lay.list_y + 2, lay.list_x + 1);
    try fb.writeStyled(border_st, "│");
    try renderTableHeaderRow(fb, lay, hdr_st);
    try fb.writeStyled(border_st, "│");
    if (lay.mode != .split) try fb.append(ansi.reset_sgr ++ ansi.clear_eol);

    // Body rows
    const total = st.visible.items.len;
    const body_h = lay.list_body_h;
    const sb_pos: ?usize = if (total > body_h and body_h > 0)
        (st.offset * (body_h - 1)) / @max(@as(usize, 1), total - body_h)
    else
        null;

    for (0..body_h) |row_idx| {
        const y = lay.list_y + 3 + row_idx;
        try fb.moveTo(y, lay.list_x + 1);
        try fb.writeStyled(border_st, "│");

        const pkg_idx = st.offset + row_idx;
        const has_sb = total > body_h;
        const row_w = if (has_sb and inner_w > 1) inner_w - 1 else inner_w;

        if (pkg_idx < total) {
            const p = st.visible.items[pkg_idx];
            const is_sel = pkg_idx == st.cursor;
            try renderPackageRow(fb, p, is_sel, row_w, lay, st.icons, st.now_secs, pal, nc);
        } else {
            try fb.setStyle(stStyle(pal.text, pal.base, false, false, nc));
            try fb.appendRepeat(" ", row_w);
        }

        if (has_sb and inner_w > 1) {
            const thumb = if (sb_pos) |sp| (sp == row_idx) else false;
            try fb.writeStyled(
                stStyle(if (thumb) pal.accent else pal.surface1, pal.base, false, false, nc),
                if (thumb) "█" else "│",
            );
        }
        try fb.writeStyled(border_st, "│");
        if (lay.mode != .split) try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
    }

    // Bottom border
    try fb.moveTo(lay.list_y + lay.list_h, lay.list_x + 1);
    try writeBoxBottom(fb, border_st, lay.list_w);
    if (lay.mode != .split) try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
}

fn colWidths(lay: Layout, content_w: usize) struct { name_w: usize, ver_w: usize, size_w: usize, date_w: usize } {
    const size_w: usize = 9;
    const date_w: usize = if (lay.show_date) 8 else 0;
    const ver_w: usize = if (lay.show_ver) 14 else 0;
    const prefix_w: usize = 4; // "▸ G "
    const fixed = prefix_w + ver_w + size_w + date_w + (if (lay.show_ver) @as(usize, 1) else 0) + (if (lay.show_date) @as(usize, 1) else 0) + 1;
    const name_w: usize = if (content_w > fixed) content_w - fixed else 4;
    return .{ .name_w = name_w, .ver_w = ver_w, .size_w = size_w, .date_w = date_w };
}

fn renderTableHeaderRow(fb: *FrameBuf, lay: Layout, st_hdr: Style) !void {
    const w = lay.list_inner_w;
    const cols = colWidths(lay, w);
    try fb.writePadded(st_hdr, "  Name", 4 + cols.name_w);
    if (lay.show_ver) {
        try fb.writeStyled(st_hdr, " ");
        try fb.writePadded(st_hdr, "Version", cols.ver_w);
    }
    try fb.writeStyled(st_hdr, " ");
    try fb.writePadded(st_hdr, "Size", cols.size_w);
    if (lay.show_date) {
        try fb.writeStyled(st_hdr, " ");
        try fb.writePadded(st_hdr, "Installed", cols.date_w);
    }
    // Fill any leftover width
    const used = 4 + cols.name_w + (if (lay.show_ver) 1 + cols.ver_w else 0) + 1 + cols.size_w + (if (lay.show_date) 1 + cols.date_w else 0);
    if (used < w) {
        try fb.setStyle(st_hdr);
        try fb.appendRepeat(" ", w - used);
    }
}

fn renderPackageRow(
    fb: *FrameBuf,
    p: dnf.Package,
    is_sel: bool,
    row_w: usize,
    lay: Layout,
    icons: bool,
    now_secs: i64,
    pal: theme.Palette,
    nc: bool,
) !void {
    const bg = if (is_sel) pal.surface0 else pal.base;
    const fg = if (is_sel) pal.text else pal.subtext1;
    const cols = colWidths(lay, row_w);

    const marker = if (is_sel) "▸ " else "  ";
    try fb.writeStyled(stStyle(if (is_sel) pal.accent else pal.overlay0, bg, is_sel, false, nc), marker);

    const kl = p.kindLabel();
    const glyph = theme.Icons.kindGlyph(kl, icons);
    try fb.writeStyled(stStyle(theme.kindColor(pal, kl), bg, false, false, nc), glyph);
    try fb.writeStyled(stStyle(fg, bg, false, false, nc), " ");

    // Name
    try fb.setStyle(stStyle(fg, bg, is_sel, false, nc));
    const name_fit = ansi.sliceToWidth(p.name, cols.name_w);
    if (ansi.displayWidth(p.name) > cols.name_w and cols.name_w > 1) {
        const trunc = ansi.sliceToWidth(p.name, cols.name_w - 1);
        try fb.writeSanitized(trunc.slice);
        try fb.append("…");
        if (trunc.cols + 1 < cols.name_w) try fb.appendRepeat(" ", cols.name_w - trunc.cols - 1);
    } else {
        try fb.writeSanitized(name_fit.slice);
        if (name_fit.cols < cols.name_w) try fb.appendRepeat(" ", cols.name_w - name_fit.cols);
    }

    if (lay.show_ver) {
        try fb.writeStyled(stStyle(pal.subtext0, bg, false, false, nc), " ");
        try fb.writePadded(stStyle(pal.subtext0, bg, false, false, nc), p.evr, cols.ver_w);
    }

    var sz_buf: [24]u8 = undefined;
    const sz_str = format.humanSize(p.size, &sz_buf);
    try fb.writeStyled(stStyle(pal.subtext0, bg, false, false, nc), " ");
    try fb.writePadded(stStyle(pal.sapphire, bg, false, false, nc), sz_str, cols.size_w);

    if (lay.show_date) {
        var dt_buf: [24]u8 = undefined;
        const dt_str = format.relDate(p.install_time, now_secs, &dt_buf);
        try fb.writeStyled(stStyle(pal.subtext0, bg, false, false, nc), " ");
        try fb.writePadded(stStyle(pal.overlay1, bg, false, false, nc), dt_str, cols.date_w);
    }

    const used = 4 + cols.name_w + (if (lay.show_ver) 1 + cols.ver_w else 0) + 1 + cols.size_w + (if (lay.show_date) 1 + cols.date_w else 0);
    if (used < row_w) {
        try fb.setStyle(stStyle(fg, bg, false, false, nc));
        try fb.appendRepeat(" ", row_w - used);
    }
}

fn renderInspectorPane(fb: *FrameBuf, st: *const State, lay: Layout, pal: theme.Palette, nc: bool) !void {
    if (lay.det_w < 4 or lay.det_h < 3) return;
    const border_fg = if (st.focused == .details) pal.accent else pal.surface1;
    const border_st = stStyle(border_fg, pal.base, st.focused == .details, false, nc);
    const inner_w = lay.det_w - 2;

    // Top border
    try fb.moveTo(lay.det_y + 1, lay.det_x + 1);
    try writeBoxTop(fb, border_st, stStyle(pal.accent, pal.base, true, false, nc), " Inspector ", lay.det_w);
    try fb.append(ansi.reset_sgr ++ ansi.clear_eol);

    const body_h = lay.det_body_h;
    const p_opt = st.selected();

    // Split inspector body into metadata lines + dependencies section
    const meta_lines: usize = @min(body_h, 9);
    const deps_avail: usize = if (body_h > meta_lines + 1) body_h - meta_lines - 1 else 0;

    for (0..body_h) |row_idx| {
        try fb.moveTo(lay.det_y + 2 + row_idx, lay.det_x + 1);
        try fb.writeStyled(border_st, "│");

        if (p_opt) |p| {
            if (row_idx < meta_lines) {
                try renderInspectorMetaLine(fb, p, row_idx, inner_w, st.now_secs, pal, nc);
            } else if (row_idx == meta_lines) {
                // Dependencies divider
                var div_buf: [64]u8 = undefined;
                const div_title = std.fmt.bufPrint(&div_buf, " Deps: {s} [d] ", .{st.deps_mode.label()}) catch " Deps [d] ";
                try writeSectionRule(fb, border_st, stStyle(pal.sapphire, pal.base, true, false, nc), div_title, inner_w);
            } else {
                const dep_row = row_idx - meta_lines - 1;
                try renderDepsLine(fb, st, p, dep_row, deps_avail, inner_w, pal, nc);
            }
        } else {
            if (row_idx == 1) {
                try fb.writePadded(stStyle(pal.overlay0, pal.base, false, true, nc), " No package selected", inner_w);
            } else {
                try fb.setStyle(stStyle(pal.text, pal.base, false, false, nc));
                try fb.appendRepeat(" ", inner_w);
            }
        }

        try fb.writeStyled(border_st, "│");
        try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
    }

    // Bottom border
    try fb.moveTo(lay.det_y + lay.det_h, lay.det_x + 1);
    try writeBoxBottom(fb, border_st, lay.det_w);
    try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
}

fn renderInspectorMetaLine(
    fb: *FrameBuf,
    p: dnf.Package,
    line_idx: usize,
    w: usize,
    now_secs: i64,
    pal: theme.Palette,
    nc: bool,
) !void {
    const bg = pal.base;
    var buf: [256]u8 = undefined;
    switch (line_idx) {
        0 => {
            // Name + Kind pill + Repo pill
            const kl = p.kindLabel();
            try fb.writeStyled(stStyle(pal.text, bg, true, false, nc), " ");
            var used: usize = 1;
            const name_max = if (w > 18) w - 18 else w / 2;
            const name_fit = ansi.sliceToWidth(p.name, name_max);
            try fb.writeSanitized(name_fit.slice);
            used += name_fit.cols;

            const kind_pill = std.fmt.bufPrint(&buf, " [{s}]", .{kl}) catch "";
            if (used + kind_pill.len <= w) {
                try fb.writeStyled(stStyle(theme.kindColor(pal, kl), bg, true, false, nc), kind_pill);
                used += kind_pill.len;
            }
            if (p.repo.len > 0) {
                var rbuf: [48]u8 = undefined;
                const rpill = std.fmt.bufPrint(&rbuf, " @{s}", .{p.repo}) catch "";
                if (used + rpill.len <= w) {
                    try fb.writeStyled(stStyle(pal.green, bg, false, false, nc), rpill);
                    used += rpill.len;
                }
            }
            if (used < w) {
                try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
                try fb.appendRepeat(" ", w - used);
            }
        },
        1 => {
            const line = std.fmt.bufPrint(&buf, " EVR:     {s}.{s}", .{ p.evr, p.arch }) catch "";
            try fb.writePadded(stStyle(pal.subtext1, bg, false, false, nc), line, w);
        },
        2 => {
            var sz_buf: [24]u8 = undefined;
            var dt_buf: [24]u8 = undefined;
            var rel_buf: [24]u8 = undefined;
            const sz = format.humanSize(p.size, &sz_buf);
            const dt = format.fmtDate(p.install_time, &dt_buf);
            const rel = format.relDate(p.install_time, now_secs, &rel_buf);
            const line = std.fmt.bufPrint(&buf, " Size:    {s}  ({s}, {s})", .{ sz, dt, rel }) catch "";
            try fb.writePadded(stStyle(pal.subtext0, bg, false, false, nc), line, w);
        },
        3 => {
            const r_str = if (p.reason.len > 0) p.reason else "unknown";
            const line = std.fmt.bufPrint(&buf, " Reason:  {s}", .{r_str}) catch "";
            try fb.writePadded(stStyle(pal.subtext0, bg, false, false, nc), line, w);
        },
        4 => {
            const u_str = if (p.url.len > 0) p.url else "-";
            const line = std.fmt.bufPrint(&buf, " URL:     {s}", .{u_str}) catch "";
            try fb.writePadded(stStyle(pal.sapphire, bg, false, false, nc), line, w);
        },
        5 => {
            if (p.commands.len > 0) {
                var pos: usize = 0;
                const prefix = " Cmds:    ";
                @memcpy(buf[0..prefix.len], prefix);
                pos = prefix.len;
                for (p.commands, 0..) |cmd, idx| {
                    if (idx > 0 and pos + 2 < buf.len) {
                        buf[pos] = ',';
                        buf[pos + 1] = ' ';
                        pos += 2;
                    }
                    const n = @min(cmd.len, buf.len - pos);
                    @memcpy(buf[pos .. pos + n], cmd[0..n]);
                    pos += n;
                }
                try fb.writePadded(stStyle(pal.cli, bg, false, false, nc), buf[0..pos], w);
            } else {
                try fb.writePadded(stStyle(pal.overlay0, bg, false, false, nc), " Cmds:    -", w);
            }
        },
        6 => {
            try fb.writePadded(stStyle(pal.overlay1, bg, true, false, nc), " Summary:", w);
        },
        7, 8 => {
            // Wrap summary across lines 7 and 8
            const sum_w = if (w > 2) w - 2 else 1;
            const first_fit = ansi.sliceToWidth(p.summary, sum_w);
            if (line_idx == 7) {
                try fb.writeStyled(stStyle(pal.text, bg, false, false, nc), "  ");
                try fb.writePadded(stStyle(pal.text, bg, false, false, nc), first_fit.slice, sum_w);
            } else {
                const rest = p.summary[first_fit.slice.len..];
                const trimmed = std.mem.trimStart(u8, rest, " ");
                try fb.writeStyled(stStyle(pal.text, bg, false, false, nc), "  ");
                try fb.writePadded(stStyle(pal.subtext1, bg, false, false, nc), trimmed, sum_w);
            }
        },
        else => {
            try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
            try fb.appendRepeat(" ", w);
        },
    }
}

fn renderDepsLine(
    fb: *FrameBuf,
    st: *const State,
    p: dnf.Package,
    dep_row: usize,
    deps_avail: usize,
    w: usize,
    pal: theme.Palette,
    nc: bool,
) !void {
    const bg = pal.base;
    if (st.deps_mode == .none) {
        if (dep_row == 0) {
            try fb.writePadded(stStyle(pal.overlay0, bg, false, true, nc), " Press 'd' to inspect Requires / Required By", w);
        } else {
            try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
            try fb.appendRepeat(" ", w);
        }
        return;
    }

    const key_str = p.key(st.alloc) catch {
        try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
        try fb.appendRepeat(" ", w);
        return;
    };
    defer st.alloc.free(key_str);

    if (st.deps_loading_key) |lk| {
        if (std.mem.eql(u8, lk, key_str)) {
            if (dep_row == 0) {
                var buf: [64]u8 = undefined;
                const sp = theme.spinner_frames[st.spin % theme.spinner_frames.len];
                const msg = std.fmt.bufPrint(&buf, " {s} Loading dependencies...", .{sp}) catch " Loading...";
                try fb.writePadded(stStyle(pal.peach, bg, false, false, nc), msg, w);
            } else {
                try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
                try fb.appendRepeat(" ", w);
            }
            return;
        }
    }

    const res = st.deps_map.get(key_str) orelse {
        try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
        try fb.appendRepeat(" ", w);
        return;
    };

    if (res.err) |err_txt| {
        if (dep_row == 0) {
            var buf: [128]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, " error: {s}", .{err_txt}) catch " error";
            try fb.writePadded(stStyle(pal.red, bg, false, false, nc), msg, w);
        } else {
            try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
            try fb.appendRepeat(" ", w);
        }
        return;
    }

    const items = switch (st.deps_mode) {
        .requires => res.requires,
        .required_by => res.required_by,
        .none => &.{},
    };
    if (items.len == 0) {
        if (dep_row == 0) {
            try fb.writePadded(stStyle(pal.overlay0, bg, false, true, nc), " (none)", w);
        } else {
            try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
            try fb.appendRepeat(" ", w);
        }
        return;
    }

    const idx = st.deps_offset + dep_row;
    if (idx < items.len) {
        var buf: [256]u8 = undefined;
        const prefix = if (dep_row + 1 == deps_avail and st.deps_offset + deps_avail < items.len) " ↓ " else " • ";
        const line = std.fmt.bufPrint(&buf, "{s}{s}", .{ prefix, items[idx] }) catch items[idx];
        try fb.writePadded(stStyle(pal.subtext1, bg, false, false, nc), line, w);
    } else {
        try fb.setStyle(stStyle(pal.text, bg, false, false, nc));
        try fb.appendRepeat(" ", w);
    }
}

fn renderDetailStrip(fb: *FrameBuf, st: *const State, lay: Layout, pal: theme.Palette, nc: bool) !void {
    if (st.selected()) |p| {
        var buf: [256]u8 = undefined;
        var sz_buf: [24]u8 = undefined;
        const sz = format.humanSize(p.size, &sz_buf);
        const line = std.fmt.bufPrint(&buf, " {s} {s}.{s} · {s} · {s}", .{ p.name, p.evr, p.arch, sz, p.summary }) catch p.name;
        try fb.writePadded(stStyle(pal.subtext1, pal.surface0, false, false, nc), line, lay.term_w);
    } else {
        try fb.writePadded(stStyle(pal.overlay0, pal.surface0, false, false, nc), " No package selected", lay.term_w);
    }
    try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
}

fn renderFooter(fb: *FrameBuf, st: *const State, lay: Layout, pal: theme.Palette, nc: bool) !void {
    const bg = pal.mantle;
    const hints = " ? help · / search · j/k move · Tab kind · d deps · y copy · s/S sort · a/b/v filters · i icons · r refresh · q quit";

    var right_buf: [128]u8 = undefined;
    var right_txt: []const u8 = "";
    var right_fg = pal.green;
    if (st.err_msg) |e| {
        right_txt = std.fmt.bufPrint(&right_buf, " err: {s} ", .{e}) catch " error ";
        right_fg = pal.red;
    } else if (st.notice) |n| {
        right_txt = std.fmt.bufPrint(&right_buf, " {s} ", .{n}) catch "";
        right_fg = pal.accent;
    }

    const rw = ansi.displayWidth(right_txt);
    const left_max = if (lay.term_w > rw + 2) lay.term_w - rw else lay.term_w;
    try fb.writeEllipsis(stStyle(pal.subtext0, bg, false, false, nc), hints, left_max);
    const lw = @min(left_max, ansi.displayWidth(hints));
    if (lw + rw < lay.term_w) {
        try fb.setStyle(stStyle(pal.subtext0, bg, false, false, nc));
        try fb.appendRepeat(" ", lay.term_w - lw - rw);
    }
    if (rw > 0 and rw <= lay.term_w) {
        try fb.writeStyled(stStyle(right_fg, bg, true, false, nc), right_txt);
    }
    try fb.append(ansi.reset_sgr ++ ansi.clear_eol);
}

fn renderHelpModal(fb: *FrameBuf, lay: Layout, pal: theme.Palette, nc: bool) !void {
    const rows = [_][]const u8{
        "  j / k, ↑ / ↓     Move selection / scroll deps",
        "  g / G, PgUp/Dn   Jump top / bottom / page",
        "  Tab / 1-4        Switch Kind tab (All/Apps/CLI/Pkgs)",
        "  /                Live search (Esc clears, Enter keeps)",
        "  d                Cycle Dependencies (None/Req/ReqBy)",
        "  y                Copy package name to clipboard",
        "  a / b / v        Toggle all-user / base / dev filters",
        "  s / S            Cycle sort mode / reverse order",
        "  i / t            Toggle Nerd Font icons / cycle theme",
        "  r / R            Refresh packages / load repo origins",
        "  ? / q            Close help / Quit DNFscope",
    };
    const modal_w: usize = @min(lay.term_w -| 4, 60);
    const modal_h: usize = @min(lay.term_h -| 2, rows.len + 4);
    if (modal_w < 24 or modal_h < 6) return;

    const start_x = (lay.term_w - modal_w) / 2;
    const start_y = (lay.term_h - modal_h) / 2;
    const inner_w = modal_w - 2;
    const b_st = stStyle(pal.accent, pal.crust, true, false, nc);

    try fb.moveTo(start_y + 1, start_x + 1);
    try writeBoxTop(fb, b_st, stStyle(pal.accent, pal.crust, true, false, nc), " DNFscope Help ", modal_w);

    const content_h = modal_h - 2;
    for (0..content_h) |idx| {
        try fb.moveTo(start_y + 2 + idx, start_x + 1);
        try fb.writeStyled(b_st, "│");
        if (idx < rows.len) {
            try fb.writePadded(stStyle(pal.text, pal.crust, false, false, nc), rows[idx], inner_w);
        } else if (idx == content_h - 1) {
            try fb.writePadded(stStyle(pal.overlay1, pal.crust, false, true, nc), "  Press any key to close", inner_w);
        } else {
            try fb.setStyle(stStyle(pal.text, pal.crust, false, false, nc));
            try fb.appendRepeat(" ", inner_w);
        }
        try fb.writeStyled(b_st, "│");
    }

    try fb.moveTo(start_y + modal_h, start_x + 1);
    try writeBoxBottom(fb, b_st, modal_w);
}

fn writeBoxTop(fb: *FrameBuf, border_st: Style, title_st: Style, title: []const u8, width: usize) !void {
    if (width < 2) return;
    try fb.writeStyled(border_st, "╭─");
    var used: usize = 2;
    const max_t = if (width > 4) width - 4 else 0;
    if (max_t > 0) {
        const fit = ansi.sliceToWidth(title, max_t);
        try fb.writeStyled(title_st, fit.slice);
        used += fit.cols;
    }
    try fb.setStyle(border_st);
    if (used + 1 < width) {
        try fb.appendRepeat("─", width - used - 1);
    }
    try fb.append("╮");
}

fn writeBoxBottom(fb: *FrameBuf, border_st: Style, width: usize) !void {
    if (width < 2) return;
    try fb.writeStyled(border_st, "╰");
    try fb.appendRepeat("─", width - 2);
    try fb.append("╯");
}

fn writeSectionRule(fb: *FrameBuf, border_st: Style, title_st: Style, title: []const u8, width: usize) !void {
    if (width == 0) return;
    try fb.writeStyled(border_st, "─");
    var used: usize = 1;
    const max_t = if (width > 2) width - 2 else 0;
    if (max_t > 0) {
        const fit = ansi.sliceToWidth(title, max_t);
        try fb.writeStyled(title_st, fit.slice);
        used += fit.cols;
    }
    try fb.setStyle(border_st);
    if (used < width) {
        try fb.appendRepeat("─", width - used);
    }
}

test "renderFrame produces synchronized output for split, narrow, and help modal" {
    var st = State.init(std.testing.allocator, false, false);
    defer st.deinit();

    var pkgs = [_]dnf.Package{
        .{
            .name = "ripgrep",
            .arch = "x86_64",
            .evr = "14.1.0-1.fc41",
            .summary = "Line oriented search tool",
            .url = "https://example.com",
            .size = 5_000_000,
            .install_time = 1704153600,
            .reason = "user",
            .commands = &.{"rg"},
        },
    };
    st.all = &pkgs;
    st.rebuildRows();

    var fb = FrameBuf.init(std.testing.allocator);
    defer fb.deinit();

    // Split layout (>= 90 cols)
    st.resize(110, 32);
    try renderFrame(&fb, &st);
    try std.testing.expect(std.mem.startsWith(u8, fb.items(), ansi.sync_start));
    try std.testing.expect(std.mem.endsWith(u8, fb.items(), ansi.sync_end));
    try std.testing.expect(std.mem.indexOf(u8, fb.items(), "DNFscope") != null);
    try std.testing.expect(std.mem.indexOf(u8, fb.items(), "Inspector") != null);
    try std.testing.expect(std.mem.indexOf(u8, fb.items(), "ripgrep") != null);
    try std.testing.expect(std.mem.indexOf(u8, fb.items(), ansi.clear_eol) != null);

    // Narrow layout (< 90 cols) + Help modal
    st.resize(76, 24);
    st.help = true;
    try renderFrame(&fb, &st);
    try std.testing.expect(std.mem.indexOf(u8, fb.items(), "DNFscope Help") != null);
}

