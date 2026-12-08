pub const theme = @import("theme.zig");
pub const format = @import("format.zig");
pub const layout = @import("layout.zig");
pub const state = @import("state.zig");
pub const render = @import("render.zig");
pub const list = @import("list.zig");
pub const tui = @import("tui.zig");

pub const State = state.State;
pub const Action = state.Action;
pub const AsyncEvent = state.AsyncEvent;
pub const ListOptions = list.ListOptions;
pub const TuiOptions = tui.TuiOptions;

pub const runList = list.runList;
pub const runTui = tui.runTui;

test {
    const t = @import("std").testing;
    t.refAllDecls(@This());
    t.refAllDecls(theme);
    t.refAllDecls(format);
    t.refAllDecls(layout);
    t.refAllDecls(state);
    t.refAllDecls(render);
    t.refAllDecls(list);
    t.refAllDecls(tui);
}
