///|
let usage : String = "usage: dnf-tui [--list] [--all] [--kind <app|cli|pkg>] [--sort <date|name|size|type>] [--no-icons] [--icons]\n\n  --list                 print the filtered view as TSV and exit\n  --all                  include non-app/non-cli user packages in --list\n  --kind <app|cli|pkg>   filter --list output by package kind\n  --sort <date|name|size|type>  sort --list output (default: date)\n  --no-icons             disable Nerd Font glyphs (toggle at runtime with i)\n  --icons                force Nerd Font glyphs (default)\n"

///|
fn parse_kind(val : String) -> @dnf.KindFilter? {
  match val {
    "all" => Some(@dnf.KindFilter::KindAll)
    "app" => Some(@dnf.KindFilter::KindApp)
    "cli" => Some(@dnf.KindFilter::KindCLI)
    "pkg" => Some(@dnf.KindFilter::KindPkg)
    _ => None
  }
}

///|
fn parse_sort(val : String) -> @dnf.SortMode? {
  match val {
    "date" => Some(@dnf.SortMode::SortDate)
    "name" => Some(@dnf.SortMode::SortName)
    "size" => Some(@dnf.SortMode::SortSize)
    "type" => Some(@dnf.SortMode::SortType)
    _ => None
  }
}

///|
async fn fail_usage(msg : String) -> Unit {
  let out = "\{msg}\n\{usage}"
  @stdio.stderr.write(@utf8.encode(out)[:])
  @env.exit(2)
}

///|
async fn main {
  let mut list = false
  let mut all = false
  let mut kind = @dnf.KindFilter::KindAll
  let mut sort = @dnf.SortMode::SortDate
  let mut icons = true

  let args = @env.args()
  let mut i = 1
  while i < args.length() {
    let arg = args[i]
    if arg == "--list" {
      list = true
    } else if arg == "--all" {
      all = true
    } else if arg == "--kind" {
      if i + 1 >= args.length() {
        fail_usage("missing value for --kind")
        return
      }
      i += 1
      match parse_kind(args[i]) {
        Some(k) => kind = k
        None => {
          fail_usage("invalid --kind \"\{args[i]}\" (expected app, cli, or pkg)")
          return
        }
      }
    } else if arg.has_prefix("--kind=") {
      let val = arg[7:].to_owned()
      match parse_kind(val) {
        Some(k) => kind = k
        None => {
          fail_usage("invalid --kind \"\{val}\" (expected app, cli, or pkg)")
          return
        }
      }
    } else if arg == "--sort" {
      if i + 1 >= args.length() {
        fail_usage("missing value for --sort")
        return
      }
      i += 1
      match parse_sort(args[i]) {
        Some(s) => sort = s
        None => {
          fail_usage(
            "invalid --sort \"\{args[i]}\" (expected date, name, size, or type)",
          )
          return
        }
      }
    } else if arg.has_prefix("--sort=") {
      let val = arg[7:].to_owned()
      match parse_sort(val) {
        Some(s) => sort = s
        None => {
          fail_usage(
            "invalid --sort \"\{val}\" (expected date, name, size, or type)",
          )
          return
        }
      }
    } else if arg == "--icons" {
      icons = true
    } else if arg == "--no-icons" {
      icons = false
    } else if arg == "-h" || arg == "--help" {
      @stdio.stdout.write(@utf8.encode(usage)[:])
      return
    } else {
      fail_usage("unknown argument \"\{arg}\"")
      return
    }
    i += 1
  }

  if list {
    @app.run_list(all~, kind~, sort~) catch {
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
