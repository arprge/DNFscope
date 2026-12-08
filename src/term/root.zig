pub const ansi = @import("ansi.zig");
pub const input = @import("input.zig");
pub const tty = @import("tty.zig");

pub const Color = ansi.Color;
pub const Style = ansi.Style;
pub const FrameBuf = ansi.FrameBuf;

pub const Key = input.Key;
pub const MouseButton = input.MouseButton;
pub const MouseAction = input.MouseAction;
pub const MouseEvent = input.MouseEvent;
pub const Event = input.Event;
pub const ParsedEvent = input.ParsedEvent;

pub const Terminal = tty.Terminal;
pub const Winsize = tty.Winsize;

test {
    const t = @import("std").testing;
    t.refAllDecls(@This());
    t.refAllDecls(ansi);
    t.refAllDecls(input);
    t.refAllDecls(tty);
}
