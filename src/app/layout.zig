const std = @import("std");

pub const min_width: usize = 30;
pub const min_height: usize = 8;
pub const split_min_w: usize = 90;

pub const LayoutMode = enum {
    list, // list only (+ optional 1-line detail strip)
    stack, // list above inspector
    split, // list beside inspector
};

pub const Layout = struct {
    term_w: usize,
    term_h: usize,
    mode: LayoutMode,

    header_rows: usize, // 1 or 2 (row 0: badge/tabs/sort/spinner, row 1: search/filters)
    search_row: bool,
    body_y: usize,
    avail_h: usize,
    footer_y: usize,

    list_x: usize,
    list_y: usize,
    list_w: usize,
    list_h: usize,
    list_inner_w: usize,
    list_body_h: usize, // visible package rows inside table (excludes top/bottom border + col header)

    det_x: usize,
    det_y: usize,
    det_w: usize,
    det_h: usize,
    det_body_h: usize, // inner rows of inspector + deps

    strip: bool,
    show_ver: bool,
    show_date: bool,

    pub fn compute(raw_w: usize, raw_h: usize, custom_split_w: usize) Layout {
        const w = @max(min_width, raw_w);
        const h = @max(min_height, raw_h);

        const search_row = h >= 10;
        const header_rows: usize = if (search_row) 2 else 1;
        const footer_y = h - 1;
        const body_y = header_rows;
        const avail_h = h - header_rows - 1; // 1 for footer

        var l = Layout{
            .term_w = w,
            .term_h = h,
            .mode = .list,
            .header_rows = header_rows,
            .search_row = search_row,
            .body_y = body_y,
            .avail_h = avail_h,
            .footer_y = footer_y,
            .list_x = 0,
            .list_y = body_y,
            .list_w = w,
            .list_h = avail_h,
            .list_inner_w = 0,
            .list_body_h = 1,
            .det_x = 0,
            .det_y = body_y,
            .det_w = 0,
            .det_h = 0,
            .det_body_h = 0,
            .strip = false,
            .show_ver = false,
            .show_date = false,
        };

        if (w >= split_min_w and avail_h >= 10) {
            l.mode = .split;
            const default_det = w * 42 / 100;
            const target_det = if (custom_split_w > 0) custom_split_w else default_det;
            const max_det = @min(@as(usize, 62), w - 44);
            l.det_w = std.math.clamp(target_det, 36, max_det);
            l.list_w = w - l.det_w;
            l.list_h = avail_h;
            l.det_x = l.list_w;
            l.det_y = body_y;
            l.det_h = avail_h;
        } else if (avail_h >= 14) {
            l.mode = .stack;
            l.det_w = w;
            l.det_h = std.math.clamp(avail_h * 45 / 100, 7, avail_h - 6);
            l.list_w = w;
            l.list_h = avail_h - l.det_h;
            l.det_x = 0;
            l.det_y = body_y + l.list_h;
        } else {
            l.mode = .list;
            l.list_w = w;
            l.strip = avail_h >= 5;
            l.list_h = avail_h - @intFromBool(l.strip);
        }

        l.list_inner_w = if (l.list_w > 2) l.list_w - 2 else 1;
        // Table chrome: top border (1) + column header (1) + bottom border (1) = 3
        l.list_body_h = if (l.list_h > 3) l.list_h - 3 else 1;
        l.det_body_h = if (l.det_h > 2) l.det_h - 2 else 0;
        l.show_ver = l.list_inner_w >= 34;
        l.show_date = l.list_inner_w >= 46;
        return l;
    }

    /// Returns the 0-based visible row index if `(x, y)` is inside the package table body.
    pub fn hitTestListRow(self: Layout, x: usize, y: usize) ?usize {
        if (x < self.list_x or x >= self.list_x + self.list_w) return null;
        const rows_start_y = self.list_y + 2; // top border + column header
        const rows_end_y = rows_start_y + self.list_body_h;
        if (y >= rows_start_y and y < rows_end_y) {
            return y - rows_start_y;
        }
        return null;
    }

    pub fn isInDetailsPane(self: Layout, x: usize, y: usize) bool {
        if (self.mode == .list or self.det_w == 0 or self.det_h == 0) return false;
        return x >= self.det_x and x < self.det_x + self.det_w and
            y >= self.det_y and y < self.det_y + self.det_h;
    }
};

test "Layout.compute selects split >= 90 cols, stack < 90 cols, list when short" {
    const split = Layout.compute(120, 36, 0);
    try std.testing.expectEqual(LayoutMode.split, split.mode);
    try std.testing.expectEqual(@as(usize, 120), split.list_w + split.det_w);
    try std.testing.expect(split.show_ver);
    try std.testing.expect(split.show_date);

    const narrow = Layout.compute(89, 30, 0);
    try std.testing.expectEqual(LayoutMode.stack, narrow.mode);
    try std.testing.expectEqual(@as(usize, 89), narrow.list_w);
    try std.testing.expectEqual(@as(usize, 89), narrow.det_w);
    try std.testing.expectEqual(narrow.avail_h, narrow.list_h + narrow.det_h);

    const short = Layout.compute(100, 9, 0);
    try std.testing.expectEqual(LayoutMode.list, short.mode);
    try std.testing.expect(!short.search_row);
}

test "Layout.hitTestListRow maps terminal coordinates to table rows" {
    const lay = Layout.compute(120, 30, 0);
    try std.testing.expectEqual(@as(?usize, null), lay.hitTestListRow(5, lay.list_y));
    try std.testing.expectEqual(@as(?usize, null), lay.hitTestListRow(5, lay.list_y + 1));
    try std.testing.expectEqual(@as(?usize, 0), lay.hitTestListRow(5, lay.list_y + 2));
    try std.testing.expectEqual(@as(?usize, 1), lay.hitTestListRow(5, lay.list_y + 3));
    try std.testing.expectEqual(@as(?usize, null), lay.hitTestListRow(lay.det_x + 1, lay.list_y + 2));
}
