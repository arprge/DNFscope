const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,

    pub fn fromHex(comptime hex: []const u8) Color {
        const s = if (hex.len > 0 and hex[0] == '#') hex[1..] else hex;
        if (s.len != 6) @compileError("hex color must be 6 digits");
        return .{
            .r = parseHexByte(s[0..2]),
            .g = parseHexByte(s[2..4]),
            .b = parseHexByte(s[4..6]),
        };
    }

    pub fn eql(a: Color, b: Color) bool {
        return a.r == b.r and a.g == b.g and a.b == b.b;
    }
};

fn parseHexByte(comptime s: *const [2]u8) u8 {
    return (hexDigit(s[0]) << 4) | hexDigit(s[1]);
}

fn hexDigit(comptime c: u8) u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => @compileError("invalid hex digit"),
    };
}

pub const Style = struct {
    fg: ?Color = null,
    bg: ?Color = null,
    bold: bool = false,
    dim: bool = false,
    italic: bool = false,
    underline: bool = false,
};

pub const sync_start = "\x1b[?2026h";
pub const sync_end = "\x1b[?2026l";
pub const alt_screen_enter = "\x1b[?1049h";
pub const alt_screen_exit = "\x1b[?1049l";
pub const cursor_hide = "\x1b[?25l";
pub const cursor_show = "\x1b[?25h";
pub const mouse_enable = "\x1b[?1000h\x1b[?1002h\x1b[?1006h";
pub const mouse_disable = "\x1b[?1006l\x1b[?1002l\x1b[?1000l";
pub const clear_eol = "\x1b[K";
pub const clear_screen = "\x1b[2J\x1b[H";
pub const reset_sgr = "\x1b[0m";

pub const FrameBuf = struct {
    alloc: Allocator,
    buf: std.ArrayList(u8) = .empty,

    pub fn init(alloc: Allocator) FrameBuf {
        return .{ .alloc = alloc };
    }

    pub fn deinit(self: *FrameBuf) void {
        self.buf.deinit(self.alloc);
    }

    pub fn clearRetainingCapacity(self: *FrameBuf) void {
        self.buf.clearRetainingCapacity();
    }

    pub fn items(self: *const FrameBuf) []const u8 {
        return self.buf.items;
    }

    pub fn append(self: *FrameBuf, bytes: []const u8) !void {
        try self.buf.appendSlice(self.alloc, bytes);
    }

    pub fn appendByte(self: *FrameBuf, b: u8) !void {
        try self.buf.append(self.alloc, b);
    }

    pub fn appendRepeat(self: *FrameBuf, s: []const u8, count: usize) !void {
        for (0..count) |_| {
            try self.buf.appendSlice(self.alloc, s);
        }
    }

    pub fn print(self: *FrameBuf, comptime fmt: []const u8, args: anytype) !void {
        var tmp: [256]u8 = undefined;
        const formatted = std.fmt.bufPrint(&tmp, fmt, args) catch |err| switch (err) {
            error.NoSpaceLeft => {
                const heap_str = try std.fmt.allocPrint(self.alloc, fmt, args);
                defer self.alloc.free(heap_str);
                try self.buf.appendSlice(self.alloc, heap_str);
                return;
            },
        };
        try self.buf.appendSlice(self.alloc, formatted);
    }

    pub fn moveTo(self: *FrameBuf, row_1based: usize, col_1based: usize) !void {
        try self.print("\x1b[{d};{d}H", .{ row_1based, col_1based });
    }

    pub fn setStyle(self: *FrameBuf, style: Style) !void {
        try self.append("\x1b[0");
        if (style.bold) try self.append(";1");
        if (style.dim) try self.append(";2");
        if (style.italic) try self.append(";3");
        if (style.underline) try self.append(";4");
        if (style.fg) |fg| {
            try self.print(";38;2;{d};{d};{d}", .{ fg.r, fg.g, fg.b });
        }
        if (style.bg) |bg| {
            try self.print(";48;2;{d};{d};{d}", .{ bg.r, bg.g, bg.b });
        }
        try self.appendByte('m');
    }

    pub fn resetStyle(self: *FrameBuf) !void {
        try self.append(reset_sgr);
    }

    /// Writes sanitized text (control chars replaced with spaces) under `style`.
    pub fn writeStyled(self: *FrameBuf, style: Style, text: []const u8) !void {
        try self.setStyle(style);
        try self.writeSanitized(text);
    }

    /// Writes sanitized text truncated to `max_cols` and padded on the right with spaces.
    pub fn writePadded(self: *FrameBuf, style: Style, text: []const u8, width: usize) !void {
        try self.setStyle(style);
        const fit = sliceToWidth(text, width);
        try self.writeSanitized(fit.slice);
        if (fit.cols < width) {
            try self.appendRepeat(" ", width - fit.cols);
        }
    }

    /// Writes sanitized text truncated with an ellipsis (`…`) if it exceeds `max_cols`.
    pub fn writeEllipsis(self: *FrameBuf, style: Style, text: []const u8, max_cols: usize) !void {
        try self.setStyle(style);
        if (max_cols == 0) return;
        const w = displayWidth(text);
        if (w <= max_cols) {
            try self.writeSanitized(text);
            return;
        }
        if (max_cols == 1) {
            try self.append("…");
            return;
        }
        const fit = sliceToWidth(text, max_cols - 1);
        try self.writeSanitized(fit.slice);
        try self.append("…");
    }

    pub fn writeSanitized(self: *FrameBuf, text: []const u8) !void {
        // Fast path: pure printable ASCII without control bytes.
        var clean = true;
        for (text) |b| {
            if (b < 0x20 or b == 0x7f) {
                clean = false;
                break;
            }
        }
        if (clean) {
            try self.append(text);
            return;
        }
        for (text) |b| {
            if (b < 0x20 or b == 0x7f) {
                try self.appendByte(' ');
            } else {
                try self.appendByte(b);
            }
        }
    }
};

pub fn codepointWidth(cp: u21) usize {
    if (cp < 0x20 or (cp >= 0x7f and cp < 0xa0)) return 0;
    // Combining diacritical marks & variation selectors
    if ((cp >= 0x0300 and cp <= 0x036f) or
        (cp >= 0x1ab0 and cp <= 0x1aff) or
        (cp >= 0x1dc0 and cp <= 0x1dff) or
        (cp >= 0x20d0 and cp <= 0x20ff) or
        (cp >= 0xfe00 and cp <= 0xfe0f) or
        (cp >= 0xfe20 and cp <= 0xfe2f) or
        cp == 0x200d)
    {
        return 0;
    }
    // Wide CJK & fullwidth & common emoji blocks
    if ((cp >= 0x1100 and cp <= 0x115f) or
        cp == 0x2329 or cp == 0x232a or
        (cp >= 0x2e80 and cp <= 0x303e) or
        (cp >= 0x3041 and cp <= 0x33ff) or
        (cp >= 0x3400 and cp <= 0x4dbf) or
        (cp >= 0x4e00 and cp <= 0xa4cf) or
        (cp >= 0xac00 and cp <= 0xd7a3) or
        (cp >= 0xf900 and cp <= 0xfaff) or
        (cp >= 0xfe10 and cp <= 0xfe19) or
        (cp >= 0xfe30 and cp <= 0xfe6f) or
        (cp >= 0xff01 and cp <= 0xff60) or
        (cp >= 0xffe0 and cp <= 0xffe6) or
        (cp >= 0x1f300 and cp <= 0x1f9ff) or
        (cp >= 0x20000 and cp <= 0x2fffd) or
        (cp >= 0x30000 and cp <= 0x3fffd))
    {
        return 2;
    }
    return 1;
}

pub fn displayWidth(s: []const u8) usize {
    var total: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const len = std.unicode.utf8ByteSequenceLength(s[i]) catch {
            total += 1;
            i += 1;
            continue;
        };
        if (i + len > s.len) {
            total += 1;
            break;
        }
        const cp = std.unicode.utf8Decode(s[i .. i + len]) catch {
            total += 1;
            i += 1;
            continue;
        };
        total += codepointWidth(cp);
        i += len;
    }
    return total;
}

pub const FitSlice = struct {
    slice: []const u8,
    cols: usize,
};

pub fn sliceToWidth(s: []const u8, max_cols: usize) FitSlice {
    var cols: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const len = std.unicode.utf8ByteSequenceLength(s[i]) catch {
            if (cols + 1 > max_cols) break;
            cols += 1;
            i += 1;
            continue;
        };
        if (i + len > s.len) break;
        const cp = std.unicode.utf8Decode(s[i .. i + len]) catch {
            if (cols + 1 > max_cols) break;
            cols += 1;
            i += 1;
            continue;
        };
        const w = codepointWidth(cp);
        if (cols + w > max_cols) break;
        cols += w;
        i += len;
    }
    return .{ .slice = s[0..i], .cols = cols };
}

test "Color.fromHex parses RGB" {
    const c = Color.fromHex("#fabd2f");
    try std.testing.expectEqual(@as(u8, 0xfa), c.r);
    try std.testing.expectEqual(@as(u8, 0xbd), c.g);
    try std.testing.expectEqual(@as(u8, 0x2f), c.b);
}

test "displayWidth and sliceToWidth handle UTF-8 and wide chars" {
    try std.testing.expectEqual(@as(usize, 5), displayWidth("hello"));
    try std.testing.expectEqual(@as(usize, 4), displayWidth("日本語"[0..6])); // 2 wide chars
    try std.testing.expectEqual(@as(usize, 1), displayWidth("\xef\x8a\x87")); // Nerd Font PUA
    const fit = sliceToWidth("abcdef", 3);
    try std.testing.expectEqualStrings("abc", fit.slice);
    try std.testing.expectEqual(@as(usize, 3), fit.cols);

    const wide_fit = sliceToWidth("日本a", 3);
    try std.testing.expectEqualStrings("日", wide_fit.slice);
    try std.testing.expectEqual(@as(usize, 2), wide_fit.cols);
}

test "FrameBuf sanitizes control characters and formats SGR" {
    var fb = FrameBuf.init(std.testing.allocator);
    defer fb.deinit();

    try fb.writeStyled(.{ .fg = Color.fromHex("#ffffff"), .bold = true }, "ok\x1b[2Jbad");
    try std.testing.expect(std.mem.indexOf(u8, fb.items(), "\x1b[0;1;38;2;255;255;255m") != null);
    try std.testing.expect(std.mem.endsWith(u8, fb.items(), "ok [2Jbad"));
}
