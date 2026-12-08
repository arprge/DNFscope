const std = @import("std");

pub const MouseButton = enum {
    left,
    middle,
    right,
    wheel_up,
    wheel_down,
    none,
};

pub const MouseAction = enum {
    press,
    release,
    motion,
};

pub const MouseEvent = struct {
    x: u16, // 0-based column
    y: u16, // 0-based row
    button: MouseButton,
    action: MouseAction,
};

pub const Key = union(enum) {
    char: u21,
    enter,
    esc,
    tab,
    shift_tab,
    backspace,
    up,
    down,
    left,
    right,
    home,
    end,
    page_up,
    page_down,
    delete,
    ctrl_c,
    ctrl_u,
    ctrl_d,
    ctrl_b,
    ctrl_f,
};

pub const Event = union(enum) {
    key: Key,
    mouse: MouseEvent,
    resize,
};

pub const ParsedEvent = struct {
    event: Event,
    consumed: usize,
};

/// Parses the next input event from `buf`.
/// When `flush_esc` is true, a trailing lone `\x1b` is emitted as `.esc` instead of
/// returning `null` to wait for more bytes.
pub fn parseNext(buf: []const u8, flush_esc: bool) ?ParsedEvent {
    if (buf.len == 0) return null;

    const b0 = buf[0];
    if (b0 == 0x1b) {
        if (buf.len == 1) {
            if (flush_esc) {
                return .{ .event = .{ .key = .esc }, .consumed = 1 };
            }
            return null;
        }
        const b1 = buf[1];
        if (b1 == '[') {
            return parseCsi(buf, flush_esc);
        }
        if (b1 == 'O') {
            return parseSs3(buf, flush_esc);
        }
        // Alt+key or standalone Esc followed by another key: emit Esc first
        return .{ .event = .{ .key = .esc }, .consumed = 1 };
    }

    switch (b0) {
        '\r', '\n' => return .{ .event = .{ .key = .enter }, .consumed = 1 },
        '\t' => return .{ .event = .{ .key = .tab }, .consumed = 1 },
        0x7f, 0x08 => return .{ .event = .{ .key = .backspace }, .consumed = 1 },
        0x03 => return .{ .event = .{ .key = .ctrl_c }, .consumed = 1 },
        0x15 => return .{ .event = .{ .key = .ctrl_u }, .consumed = 1 },
        0x04 => return .{ .event = .{ .key = .ctrl_d }, .consumed = 1 },
        0x02 => return .{ .event = .{ .key = .ctrl_b }, .consumed = 1 },
        0x06 => return .{ .event = .{ .key = .ctrl_f }, .consumed = 1 },
        else => {},
    }

    if (b0 < 0x20) {
        // Ignore other control bytes
        return .{ .event = .{ .key = .{ .char = b0 } }, .consumed = 1 };
    }

    if (b0 < 0x80) {
        return .{ .event = .{ .key = .{ .char = b0 } }, .consumed = 1 };
    }

    const seq_len = std.unicode.utf8ByteSequenceLength(b0) catch {
        return .{ .event = .{ .key = .{ .char = 0xfffd } }, .consumed = 1 };
    };
    if (buf.len < seq_len) {
        if (flush_esc) {
            return .{ .event = .{ .key = .{ .char = 0xfffd } }, .consumed = 1 };
        }
        return null;
    }
    const cp = std.unicode.utf8Decode(buf[0..seq_len]) catch 0xfffd;
    return .{ .event = .{ .key = .{ .char = cp } }, .consumed = seq_len };
}

fn parseSs3(buf: []const u8, flush_esc: bool) ?ParsedEvent {
    if (buf.len < 3) {
        return if (flush_esc) .{ .event = .{ .key = .esc }, .consumed = 1 } else null;
    }
    const key: Key = switch (buf[2]) {
        'A' => .up,
        'B' => .down,
        'C' => .right,
        'D' => .left,
        'H' => .home,
        'F' => .end,
        else => return .{ .event = .{ .key = .esc }, .consumed = 1 },
    };
    return .{ .event = .{ .key = key }, .consumed = 3 };
}

fn parseCsi(buf: []const u8, flush_esc: bool) ?ParsedEvent {
    // buf[0] == 0x1b, buf[1] == '['
    if (buf.len < 3) {
        return if (flush_esc) .{ .event = .{ .key = .esc }, .consumed = 1 } else null;
    }

    // Find CSI final byte (0x40..0x7e)
    var end_idx: ?usize = null;
    var i: usize = 2;
    while (i < buf.len and i < 64) : (i += 1) {
        if (buf[i] >= 0x40 and buf[i] <= 0x7e) {
            end_idx = i;
            break;
        }
    }
    const final_idx = end_idx orelse {
        if (flush_esc or buf.len >= 64) {
            return .{ .event = .{ .key = .esc }, .consumed = 1 };
        }
        return null;
    };

    const final_byte = buf[final_idx];
    const params = buf[2..final_idx];

    if (params.len > 0 and params[0] == '<') {
        if (parseSgrMouse(params[1..], final_byte)) |mouse| {
            return .{ .event = .{ .mouse = mouse }, .consumed = final_idx + 1 };
        }
        return .{ .event = .{ .key = .esc }, .consumed = final_idx + 1 };
    }

    const key: Key = switch (final_byte) {
        'A' => .up,
        'B' => .down,
        'C' => .right,
        'D' => .left,
        'H' => .home,
        'F' => .end,
        'Z' => .shift_tab,
        '~' => blk: {
            const n = parseFirstNum(params) orelse break :blk Key.esc;
            break :blk switch (n) {
                1, 7 => .home,
                3 => .delete,
                4, 8 => .end,
                5 => .page_up,
                6 => .page_down,
                else => .esc,
            };
        },
        else => .esc,
    };
    return .{ .event = .{ .key = key }, .consumed = final_idx + 1 };
}

fn parseFirstNum(params: []const u8) ?u16 {
    if (params.len == 0) return null;
    var end: usize = 0;
    while (end < params.len and params[end] >= '0' and params[end] <= '9') : (end += 1) {}
    if (end == 0) return null;
    return std.fmt.parseInt(u16, params[0..end], 10) catch null;
}

fn parseSgrMouse(params: []const u8, final_byte: u8) ?MouseEvent {
    var it = std.mem.splitScalar(u8, params, ';');
    const b_str = it.next() orelse return null;
    const x_str = it.next() orelse return null;
    const y_str = it.next() orelse return null;
    if (it.next() != null) return null;

    const cb = std.fmt.parseInt(u16, b_str, 10) catch return null;
    const x1 = std.fmt.parseInt(u16, x_str, 10) catch return null;
    const y1 = std.fmt.parseInt(u16, y_str, 10) catch return null;

    const x: u16 = if (x1 > 0) x1 - 1 else 0;
    const y: u16 = if (y1 > 0) y1 - 1 else 0;

    const is_wheel = (cb & 64) != 0;
    const is_motion = (cb & 32) != 0;
    const low = cb & 3;

    const button: MouseButton = if (is_wheel)
        switch (low) {
            0 => .wheel_up,
            1 => .wheel_down,
            else => .none,
        }
    else switch (low) {
        0 => .left,
        1 => .middle,
        2 => .right,
        else => .none,
    };

    const action: MouseAction = if (final_byte == 'm')
        .release
    else if (is_motion)
        .motion
    else
        .press;

    return .{
        .x = x,
        .y = y,
        .button = button,
        .action = action,
    };
}

test "parseNext handles ASCII, UTF-8, and control keys" {
    const a = parseNext("a", false).?;
    try std.testing.expectEqual(Key{ .char = 'a' }, a.event.key);
    try std.testing.expectEqual(@as(usize, 1), a.consumed);

    const enter = parseNext("\r", false).?;
    try std.testing.expectEqual(Key.enter, enter.event.key);

    const ctrl_c = parseNext("\x03", false).?;
    try std.testing.expectEqual(Key.ctrl_c, ctrl_c.event.key);

    const utf8 = parseNext("éx", false).?;
    try std.testing.expectEqual(Key{ .char = 0xe9 }, utf8.event.key);
    try std.testing.expectEqual(@as(usize, 2), utf8.consumed);
}

test "parseNext handles CSI arrows, shift-tab, page keys, and standalone Esc" {
    try std.testing.expect(parseNext("\x1b", false) == null);
    const esc = parseNext("\x1b", true).?;
    try std.testing.expectEqual(Key.esc, esc.event.key);

    const up = parseNext("\x1b[A", false).?;
    try std.testing.expectEqual(Key.up, up.event.key);
    try std.testing.expectEqual(@as(usize, 3), up.consumed);

    const stab = parseNext("\x1b[Z", false).?;
    try std.testing.expectEqual(Key.shift_tab, stab.event.key);

    const pgdn = parseNext("\x1b[6~", false).?;
    try std.testing.expectEqual(Key.page_down, pgdn.event.key);
    try std.testing.expectEqual(@as(usize, 4), pgdn.consumed);
}

test "parseNext handles SGR mouse press, release, motion, and wheel" {
    const press = parseNext("\x1b[<0;12;5M", false).?;
    try std.testing.expectEqual(@as(u16, 11), press.event.mouse.x);
    try std.testing.expectEqual(@as(u16, 4), press.event.mouse.y);
    try std.testing.expectEqual(MouseButton.left, press.event.mouse.button);
    try std.testing.expectEqual(MouseAction.press, press.event.mouse.action);

    const rel = parseNext("\x1b[<0;12;5m", false).?;
    try std.testing.expectEqual(MouseAction.release, rel.event.mouse.action);

    const wheel = parseNext("\x1b[<64;3;9M", false).?;
    try std.testing.expectEqual(MouseButton.wheel_up, wheel.event.mouse.button);
    try std.testing.expectEqual(MouseAction.press, wheel.event.mouse.action);
}
