///|
pub(all) struct Palette {
  name : String
  crust : @term.Color
  mantle : @term.Color
  base : @term.Color
  surface0 : @term.Color
  surface1 : @term.Color
  surface2 : @term.Color
  overlay0 : @term.Color
  overlay1 : @term.Color
  subtext0 : @term.Color
  subtext1 : @term.Color
  text : @term.Color
  accent : @term.Color
  sapphire : @term.Color
  green : @term.Color
  peach : @term.Color
  red : @term.Color
  app : @term.Color
  cli : @term.Color
  pkg : @term.Color
}

///|
let gruvbox : Palette = {
  name: "gruvbox",
  crust: @term.Color::hex("#141617"),
  mantle: @term.Color::hex("#1d2021"),
  base: @term.Color::hex("#282828"),
  surface0: @term.Color::hex("#3c3836"),
  surface1: @term.Color::hex("#504945"),
  surface2: @term.Color::hex("#665c54"),
  overlay0: @term.Color::hex("#7c6f64"),
  overlay1: @term.Color::hex("#928374"),
  subtext0: @term.Color::hex("#a89984"),
  subtext1: @term.Color::hex("#bdae93"),
  text: @term.Color::hex("#ebdbb2"),
  accent: @term.Color::hex("#fabd2f"),
  sapphire: @term.Color::hex("#83a598"),
  green: @term.Color::hex("#b8bb26"),
  peach: @term.Color::hex("#fe8019"),
  red: @term.Color::hex("#fb4934"),
  app: @term.Color::hex("#d3869b"),
  cli: @term.Color::hex("#8ec07c"),
  pkg: @term.Color::hex("#a89984"),
}

///|
let monokai : Palette = {
  name: "monokai",
  crust: @term.Color::hex("#141510"),
  mantle: @term.Color::hex("#1d1e19"),
  base: @term.Color::hex("#272822"),
  surface0: @term.Color::hex("#3e3d32"),
  surface1: @term.Color::hex("#49483e"),
  surface2: @term.Color::hex("#5b5a4d"),
  overlay0: @term.Color::hex("#75715e"),
  overlay1: @term.Color::hex("#90908a"),
  subtext0: @term.Color::hex("#a8a89f"),
  subtext1: @term.Color::hex("#cfcfc2"),
  text: @term.Color::hex("#f8f8f2"),
  accent: @term.Color::hex("#66d9ef"),
  sapphire: @term.Color::hex("#66d9ef"),
  green: @term.Color::hex("#a6e22e"),
  peach: @term.Color::hex("#fd971f"),
  red: @term.Color::hex("#f92672"),
  app: @term.Color::hex("#ae81ff"),
  cli: @term.Color::hex("#a6e22e"),
  pkg: @term.Color::hex("#a8a89f"),
}

///|
let mocha : Palette = {
  name: "mocha",
  crust: @term.Color::hex("#11111b"),
  mantle: @term.Color::hex("#181825"),
  base: @term.Color::hex("#1e1e2e"),
  surface0: @term.Color::hex("#313244"),
  surface1: @term.Color::hex("#45475a"),
  surface2: @term.Color::hex("#585b70"),
  overlay0: @term.Color::hex("#6c7086"),
  overlay1: @term.Color::hex("#7f849c"),
  subtext0: @term.Color::hex("#a6adc8"),
  subtext1: @term.Color::hex("#bac2de"),
  text: @term.Color::hex("#cdd6f4"),
  accent: @term.Color::hex("#b4befe"),
  sapphire: @term.Color::hex("#74c7ec"),
  green: @term.Color::hex("#a6e3a1"),
  peach: @term.Color::hex("#fab387"),
  red: @term.Color::hex("#f38ba8"),
  app: @term.Color::hex("#cba6f7"),
  cli: @term.Color::hex("#94e2d5"),
  pkg: @term.Color::hex("#7f849c"),
}

///|
let flavors : Array[Palette] = [gruvbox, monokai, mocha]

///|
let theme_ref : Ref[Palette] = Ref(gruvbox)

///|
let theme_idx_ref : Ref[Int] = Ref(0)

///|
fn theme() -> Palette {
  theme_ref.val
}

///|
pub fn set_theme(i : Int) -> Unit {
  let n = flavors.length()
  let idx = (i % n + n) % n
  theme_idx_ref.val = idx
  theme_ref.val = flavors[idx]
}

///|
pub fn theme_index(name : String) -> Int {
  for i in 0..<flavors.length() {
    if flavors[i].name == name {
      return i
    }
  }
  -1
}

///|
pub fn theme_names() -> String {
  let names = flavors.map(fn(f) { f.name })
  names.join(", ")
}

///|
let icon_app : String = "\u{f2d0}"

///|
let icon_cli : String = "\u{f120}"

///|
let icon_pkg : String = "\u{f187}"

///|
let spinner_frames : Array[String] = [
  "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏",
]

///|
fn paint(fg : @term.Color, bg : @term.Color) -> @term.Style {
  @term.Style::new().fg(fg).bg(bg)
}

///|
fn canvas(bg : @term.Color) -> @term.Style {
  @term.Style::new().bg(bg)
}

///|
fn kind_color(kind : String) -> @term.Color {
  let t = theme()
  match kind {
    "app" => t.app
    "cli" => t.cli
    _ => t.pkg
  }
}

///|
fn kind_icon(kind : String) -> String {
  match kind {
    "app" => icon_app
    "cli" => icon_cli
    _ => icon_pkg
  }
}
