const term = @import("term");
const Color = term.Color;
const Style = term.Style;

pub const Palette = struct {
    name: []const u8,
    crust: Color,
    mantle: Color,
    base: Color,
    surface0: Color,
    surface1: Color,
    surface2: Color,
    overlay0: Color,
    overlay1: Color,
    subtext0: Color,
    subtext1: Color,
    text: Color,
    accent: Color,
    sapphire: Color,
    green: Color,
    peach: Color,
    red: Color,
    app: Color,
    cli: Color,
    pkg: Color,
};

pub const catppuccin_mocha = Palette{
    .name = "mocha",
    .crust = Color.fromHex("#11111b"),
    .mantle = Color.fromHex("#181825"),
    .base = Color.fromHex("#1e1e2e"),
    .surface0 = Color.fromHex("#313244"),
    .surface1 = Color.fromHex("#45475a"),
    .surface2 = Color.fromHex("#585b70"),
    .overlay0 = Color.fromHex("#6c7086"),
    .overlay1 = Color.fromHex("#7f849c"),
    .subtext0 = Color.fromHex("#a6adc8"),
    .subtext1 = Color.fromHex("#bac2de"),
    .text = Color.fromHex("#cdd6f4"),
    .accent = Color.fromHex("#b4befe"),
    .sapphire = Color.fromHex("#74c7ec"),
    .green = Color.fromHex("#a6e3a1"),
    .peach = Color.fromHex("#fab387"),
    .red = Color.fromHex("#f38ba8"),
    .app = Color.fromHex("#cba6f7"),
    .cli = Color.fromHex("#94e2d5"),
    .pkg = Color.fromHex("#7f849c"),
};

pub const gruvbox_dark = Palette{
    .name = "gruvbox",
    .crust = Color.fromHex("#141617"),
    .mantle = Color.fromHex("#1d2021"),
    .base = Color.fromHex("#282828"),
    .surface0 = Color.fromHex("#3c3836"),
    .surface1 = Color.fromHex("#504945"),
    .surface2 = Color.fromHex("#665c54"),
    .overlay0 = Color.fromHex("#7c6f64"),
    .overlay1 = Color.fromHex("#928374"),
    .subtext0 = Color.fromHex("#a89984"),
    .subtext1 = Color.fromHex("#bdae93"),
    .text = Color.fromHex("#ebdbb2"),
    .accent = Color.fromHex("#fabd2f"),
    .sapphire = Color.fromHex("#83a598"),
    .green = Color.fromHex("#b8bb26"),
    .peach = Color.fromHex("#fe8019"),
    .red = Color.fromHex("#fb4934"),
    .app = Color.fromHex("#d3869b"),
    .cli = Color.fromHex("#8ec07c"),
    .pkg = Color.fromHex("#a89984"),
};

pub const monokai_pro = Palette{
    .name = "monokai",
    .crust = Color.fromHex("#141510"),
    .mantle = Color.fromHex("#1d1e19"),
    .base = Color.fromHex("#272822"),
    .surface0 = Color.fromHex("#3e3d32"),
    .surface1 = Color.fromHex("#49483e"),
    .surface2 = Color.fromHex("#5b5a4d"),
    .overlay0 = Color.fromHex("#75715e"),
    .overlay1 = Color.fromHex("#90908a"),
    .subtext0 = Color.fromHex("#a8a89f"),
    .subtext1 = Color.fromHex("#cfcfc2"),
    .text = Color.fromHex("#f8f8f2"),
    .accent = Color.fromHex("#66d9ef"),
    .sapphire = Color.fromHex("#66d9ef"),
    .green = Color.fromHex("#a6e22e"),
    .peach = Color.fromHex("#fd971f"),
    .red = Color.fromHex("#f92672"),
    .app = Color.fromHex("#ae81ff"),
    .cli = Color.fromHex("#a6e22e"),
    .pkg = Color.fromHex("#a8a89f"),
};

pub const palettes = [_]Palette{
    catppuccin_mocha,
    gruvbox_dark,
    monokai_pro,
};

pub const spinner_frames = [_][]const u8{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };

pub const Icons = struct {
    pub const nf_app = "\u{f2d0}";
    pub const nf_cli = "\u{f120}";
    pub const nf_pkg = "\u{f187}";
    pub const nf_search = "\u{f002}";
    pub const nf_date = "\u{f133}";
    pub const nf_size = "\u{f0a0}";

    pub const ascii_app = "A";
    pub const ascii_cli = ">";
    pub const ascii_pkg = "#";
    pub const ascii_search = "/";

    pub fn kindGlyph(kind_label: []const u8, nerd_fonts: bool) []const u8 {
        if (nerd_fonts) {
            if (std.mem.eql(u8, kind_label, "app")) return nf_app;
            if (std.mem.eql(u8, kind_label, "cli")) return nf_cli;
            return nf_pkg;
        }
        if (std.mem.eql(u8, kind_label, "app")) return ascii_app;
        if (std.mem.eql(u8, kind_label, "cli")) return ascii_cli;
        return ascii_pkg;
    }

    pub fn searchGlyph(nerd_fonts: bool) []const u8 {
        return if (nerd_fonts) nf_search else ascii_search;
    }
};

pub fn kindColor(pal: Palette, kind_label: []const u8) Color {
    if (std.mem.eql(u8, kind_label, "app")) return pal.app;
    if (std.mem.eql(u8, kind_label, "cli")) return pal.cli;
    return pal.pkg;
}

pub fn styleOf(fg: ?Color, bg: ?Color, no_color: bool) Style {
    if (no_color) return .{};
    return .{ .fg = fg, .bg = bg };
}

const std = @import("std");

test "Icons.kindGlyph returns Nerd Font or ASCII fallback" {
    try std.testing.expectEqualStrings(Icons.nf_app, Icons.kindGlyph("app", true));
    try std.testing.expectEqualStrings(Icons.ascii_app, Icons.kindGlyph("app", false));
    try std.testing.expectEqualStrings(Icons.ascii_cli, Icons.kindGlyph("cli", false));
    try std.testing.expectEqualStrings(Icons.ascii_pkg, Icons.kindGlyph("pkg", false));
}
