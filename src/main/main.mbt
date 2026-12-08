///|
let usage : String = "usage: dnf-tui [--list] [--no-icons] [--icons]\n\n  --list       print the default view as TSV and exit\n  --no-icons   disable Nerd Font glyphs (toggle at runtime with i)\n  --icons      force Nerd Font glyphs (default)\n"

///|
async fn main {
  let mut list = false
  let mut icons = true

  let args = @env.args()
  for i in 1..<args.length() {
    let arg = args[i]
    match arg {
      "--list" => list = true
      "--icons" => icons = true
      "--no-icons" => icons = false
      "-h" | "--help" => {
        @stdio.stdout.write(@utf8.encode(usage)[:])
        return
      }
      _ => {
        let msg = "unknown argument \"\{arg}\"\n\{usage}"
        @stdio.stderr.write(@utf8.encode(msg)[:])
        @env.exit(2)
      }
    }
  }

  if list {
    @app.run_list() catch {
      err => {
        let msg = "dnf-tui: \{err}\n"
        @stdio.stderr.write(@utf8.encode(msg)[:])
        @env.exit(1)
      }
    }
    return
  }

  @app.run_tui(icons) catch {
    err => {
      let msg = "\{err}\n"
      @stdio.stderr.write(@utf8.encode(msg)[:])
      @env.exit(1)
    }
  }
}
