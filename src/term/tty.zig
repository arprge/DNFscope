const std = @import("std");
const posix = std.posix;
const ansi = @import("ansi.zig");

var sigwinch_pending: std.atomic.Value(bool) = std.atomic.Value(bool).init(false);

fn handleSigwinch(_: posix.SIG) callconv(.c) void {
    sigwinch_pending.store(true, .release);
}

pub const Winsize = struct {
    cols: u16,
    rows: u16,
};

pub const Terminal = struct {
    in_fd: posix.fd_t,
    out_fd: posix.fd_t,
    orig: posix.termios,
    active: bool = false,

    pub fn open() !Terminal {
        const in_fd = posix.STDIN_FILENO;
        const out_fd = posix.STDOUT_FILENO;
        const orig = posix.tcgetattr(in_fd) catch return error.NotATty;
        _ = posix.tcgetattr(out_fd) catch return error.NotATty;
        var raw = orig;
        raw.iflag.IXON = false;
        raw.iflag.ICRNL = false;
        raw.iflag.BRKINT = false;
        raw.iflag.INPCK = false;
        raw.iflag.ISTRIP = false;

        raw.oflag.OPOST = false;

        raw.cflag.CSIZE = .CS8;

        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.lflag.ISIG = false;
        raw.lflag.IEXTEN = false;

        raw.cc[@intFromEnum(posix.V.MIN)] = 1;
        raw.cc[@intFromEnum(posix.V.TIME)] = 0;

        try posix.tcsetattr(in_fd, .FLUSH, raw);

        var sa: posix.Sigaction = .{
            .handler = .{ .handler = handleSigwinch },
            .mask = posix.sigemptyset(),
            .flags = 0,
        };
        posix.sigaction(.WINCH, &sa, null);

        var term = Terminal{
            .in_fd = in_fd,
            .out_fd = out_fd,
            .orig = orig,
            .active = true,
        };
        errdefer term.deinit();

        try term.writeAll(ansi.alt_screen_enter ++ ansi.cursor_hide ++ ansi.mouse_enable);
        return term;
    }

    pub fn deinit(self: *Terminal) void {
        if (!self.active) return;
        self.active = false;
        self.writeAll(ansi.mouse_disable ++ ansi.cursor_show ++ ansi.alt_screen_exit ++ ansi.reset_sgr) catch {};
        posix.tcsetattr(self.in_fd, .FLUSH, self.orig) catch {};
    }

    pub fn getWinsize(self: *const Terminal) Winsize {
        var ws: posix.winsize = .{
            .row = 24,
            .col = 80,
            .xpixel = 0,
            .ypixel = 0,
        };
        const rc = posix.system.ioctl(self.out_fd, posix.T.IOCGWINSZ, @intFromPtr(&ws));
        if (posix.errno(rc) == .SUCCESS and ws.col > 0 and ws.row > 0) {
            return .{ .cols = ws.col, .rows = ws.row };
        }
        return .{ .cols = 80, .rows = 24 };
    }

    pub fn consumeResize() bool {
        return sigwinch_pending.swap(false, .acq_rel);
    }

    /// Waits up to `timeout_ms` for input or SIGWINCH. Returns bytes read (0 on timeout/interrupt).
    pub fn pollRead(self: *const Terminal, buf: []u8, timeout_ms: i32) !usize {
        var fds = [_]posix.pollfd{
            .{
                .fd = self.in_fd,
                .events = posix.POLL.IN,
                .revents = 0,
            },
        };
        const ready = posix.poll(&fds, timeout_ms) catch |err| return err;
        if (ready == 0 or (fds[0].revents & posix.POLL.IN) == 0) {
            return 0;
        }
        return posix.read(self.in_fd, buf) catch |err| switch (err) {
            error.WouldBlock => 0,
            else => err,
        };
    }

    pub fn writeAll(self: *const Terminal, bytes: []const u8) !void {
        var written: usize = 0;
        while (written < bytes.len) {
            const slice = bytes[written..];
            const rc = posix.system.write(self.out_fd, slice.ptr, slice.len);
            switch (posix.errno(rc)) {
                .SUCCESS => {
                    const n: usize = @intCast(rc);
                    if (n == 0) return error.WriteZero;
                    written += n;
                },
                .AGAIN, .INTR => continue,
                else => return error.WriteFailed,
            }
        }
    }
};

test "Terminal.consumeResize resets pending flag" {
    sigwinch_pending.store(true, .release);
    try std.testing.expect(Terminal.consumeResize());
    try std.testing.expect(!Terminal.consumeResize());
}
