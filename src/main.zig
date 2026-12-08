const std = @import("std");
const dnf = @import("dnf");
const app = @import("app");

pub const CliArgs = struct {
    help: bool = false,
    list: bool = false,
    all_user: bool = false,
    kind: dnf.KindFilter = .all,
    sort_mode: dnf.SortMode = .date,
    icons: bool = true,
};

pub const ParseError = error{
    MissingValue,
    InvalidKind,
    InvalidSort,
    UnknownFlag,
};

pub fn parseArgsSlice(args: []const []const u8) ParseError!CliArgs {
    var out = CliArgs{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            out.help = true;
        } else if (std.mem.eql(u8, arg, "--list")) {
            out.list = true;
        } else if (std.mem.eql(u8, arg, "--all")) {
            out.all_user = true;
        } else if (std.mem.eql(u8, arg, "--no-icons")) {
            out.icons = false;
        } else if (std.mem.eql(u8, arg, "--icons")) {
            out.icons = true;
        } else if (std.mem.eql(u8, arg, "--kind")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            out.kind = parseKind(args[i]) orelse return error.InvalidKind;
        } else if (std.mem.startsWith(u8, arg, "--kind=")) {
            out.kind = parseKind(arg["--kind=".len..]) orelse return error.InvalidKind;
        } else if (std.mem.eql(u8, arg, "--sort")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            out.sort_mode = parseSort(args[i]) orelse return error.InvalidSort;
        } else if (std.mem.startsWith(u8, arg, "--sort=")) {
            out.sort_mode = parseSort(arg["--sort=".len..]) orelse return error.InvalidSort;
        } else {
            return error.UnknownFlag;
        }
    }
    return out;
}

fn parseKind(s: []const u8) ?dnf.KindFilter {
    if (std.mem.eql(u8, s, "all")) return .all;
    if (std.mem.eql(u8, s, "app")) return .app;
    if (std.mem.eql(u8, s, "cli")) return .cli;
    if (std.mem.eql(u8, s, "pkg")) return .pkg;
    return null;
}

fn parseSort(s: []const u8) ?dnf.SortMode {
    if (std.mem.eql(u8, s, "date")) return .date;
    if (std.mem.eql(u8, s, "name")) return .name;
    if (std.mem.eql(u8, s, "size")) return .size;
    if (std.mem.eql(u8, s, "type")) return .type;
    return null;
}

const usage_text =
    \\DNFscope - Fast TUI explorer for installed DNF/RPM packages
    \\
    \\Usage:
    \\  dnfscope [options]
    \\
    \\Options:
    \\  --list                  Print matching packages to stdout and exit
    \\  --all                   Include dependency-installed user packages
    \\  --kind <app|cli|pkg|all> Filter by package kind (default: all)
    \\  --sort <date|name|size|type> Sort order (default: date)
    \\  --icons                 Enable Nerd Font icons (default)
    \\  --no-icons              Disable Nerd Font icons (ASCII fallback)
    \\  -h, --help              Show this help message
    \\
;

pub fn main(init: std.process.Init) !void {
    const alloc = init.gpa;
    const arena = init.arena.allocator();

    var out_buf: [4096]u8 = undefined;
    var out_fw: std.Io.File.Writer = .init(.stdout(), init.io, &out_buf);
    var err_buf: [1024]u8 = undefined;
    var err_fw: std.Io.File.Writer = .init(.stderr(), init.io, &err_buf);

    const raw_args = try init.minimal.args.toSlice(arena);
    const cli_args = if (raw_args.len > 1) raw_args[1..] else &[_][]const u8{};

    const parsed = parseArgsSlice(cli_args) catch |err| {
        try err_fw.interface.print("dnfscope: invalid arguments ({s})\nRun 'dnfscope --help' for usage.\n", .{@errorName(err)});
        try err_fw.interface.flush();
        std.process.exit(2);
    };

    if (parsed.help) {
        try out_fw.interface.writeAll(usage_text);
        try out_fw.interface.flush();
        return;
    }

    if (parsed.list) {
        try app.runList(alloc, init.io, &out_fw.interface, &err_fw.interface, .{
            .all_user = parsed.all_user,
            .kind = parsed.kind,
            .sort_mode = parsed.sort_mode,
        });
        return;
    }

    try app.runTui(alloc, init.io, init.environ_map, .{
        .icons = parsed.icons,
        .kind = parsed.kind,
        .sort_mode = parsed.sort_mode,
        .all_user = parsed.all_user,
    });
}

test "parseArgsSlice parses flags and rejects invalid options" {
    const p1 = try parseArgsSlice(&.{ "--list", "--all", "--kind", "cli", "--sort", "name", "--no-icons" });
    try std.testing.expect(p1.list);
    try std.testing.expect(p1.all_user);
    try std.testing.expectEqual(dnf.KindFilter.cli, p1.kind);
    try std.testing.expectEqual(dnf.SortMode.name, p1.sort_mode);
    try std.testing.expect(!p1.icons);

    const p2 = try parseArgsSlice(&.{ "--kind=app", "--sort=size", "--icons", "-h" });
    try std.testing.expect(p2.help);
    try std.testing.expectEqual(dnf.KindFilter.app, p2.kind);
    try std.testing.expectEqual(dnf.SortMode.size, p2.sort_mode);
    try std.testing.expect(p2.icons);

    try std.testing.expectError(error.UnknownFlag, parseArgsSlice(&.{"--bogus"}));
    try std.testing.expectError(error.MissingValue, parseArgsSlice(&.{"--kind"}));
    try std.testing.expectError(error.InvalidKind, parseArgsSlice(&.{ "--kind", "nope" }));
    try std.testing.expectError(error.InvalidSort, parseArgsSlice(&.{ "--sort", "nope" }));
}

test {
    std.testing.refAllDecls(@This());
}
