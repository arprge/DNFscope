///|
/// One rpm call yields metadata plus every file owned by every package.
const RPM_QUERY_FORMAT : String = "\u{01}%{NAME}\t%{ARCH}\t%{VERSION}-%{RELEASE}\t%{SIZE}\t%{INSTALLTIME}\t%{SUMMARY}\t%{URL}\n[%{FILENAMES}\t%{FILEMODES}\n]"

///|
let system_components : Array[String] = [
  "sddm", "qt6ct", "darkly", "jemalloc", "quickshell", "polkit-kde", "plasma-browser-integration",
  "kf6-kconfig",
]

///|
fn is_system_component(name : String) -> Bool {
  system_components.contains(name)
}

///|
fn is_dev_name(name : String) -> Bool {
  let lower = name.to_lower()
  for
    suffix in [
      "-devel", "-static", "-headers", "-debuginfo", "-debugsource", "-doc", "-docs",
      "-libs",
    ] {
    if lower.has_suffix(suffix) {
      return true
    }
  }
  match lower.rev_find("-langpack") {
    Some(idx) => {
      // Matches -(langpacks?.*)
      let rest = lower[idx + 9:].to_owned()
      rest == "" || rest.has_prefix("s") || !rest.contains("-")
    }
    None => false
  }
}

///|
fn is_dev_summary(summary : String) -> Bool {
  let lower = summary.to_lower()
  for
    prefix in [
      "development files", "header files", "libraries and headers", "static libraries",
      "documentation for", "language packs",
    ] {
    if lower.has_prefix(prefix) {
      return true
    }
  }
  false
}

///|
/// Matches `^/(?:usr/(?:local/)?)?s?bin/[^/]+$`.
fn is_bin_path(path : String) -> Bool {
  let rest = if path.has_prefix("/usr/local/sbin/") {
    path[16:].to_owned()
  } else if path.has_prefix("/usr/local/bin/") {
    path[15:].to_owned()
  } else if path.has_prefix("/usr/sbin/") {
    path[10:].to_owned()
  } else if path.has_prefix("/usr/bin/") {
    path[9:].to_owned()
  } else if path.has_prefix("/sbin/") {
    path[6:].to_owned()
  } else if path.has_prefix("/bin/") {
    path[5:].to_owned()
  } else {
    return false
  }
  rest != "" && !rest.contains("/")
}

///|
fn dedup_sorted(items : Array[String]) -> Array[String] {
  if items.length() <= 1 {
    return items
  }
  items.sort()
  let uniq : Array[String] = [items[0]]
  for i = 1; i < items.length(); i = i + 1 {
    if items[i] != uniq[uniq.length() - 1] {
      uniq.push(items[i])
    }
  }
  uniq
}

///|
/// BuildPackages scans the rpmdb once and keeps only packages the user asked
/// for.
pub async fn build_packages(
  include_repos : Bool,
) -> (Array[Package], Bool, Bool) {
  let reasons = load_reasons()
  let (base, base_found) = load_base_names() catch { _ => (Map([]), false) }
  if include_repos {
    let mut repos : Map[String, String] = Map([])
    let mut repos_ok = false
    let mut pkgs : Array[Package] = []
    @async.with_task_group(group => {
      group.spawn_bg(async fn() {
        try {
          repos = load_installed_repos()
          repos_ok = true
        } catch {
          _ => repos_ok = false
        }
      })
      pkgs = scan_rpm(reasons, base, base_found)
    })
    return (finish_packages(pkgs, repos), base_found, repos_ok)
  }
  let pkgs = scan_rpm(reasons, base, base_found)
  (finish_packages(pkgs, Map([])), base_found, false)
}

///|
fn finish_packages(
  pkgs : Array[Package],
  repos : Map[String, String],
) -> Array[Package] {
  let out : Array[Package] = []
  for p in pkgs {
    let cmds = dedup_sorted(p.commands)
    let repo = match repos.get(p.repo_key()) {
      Some(r) => r
      None => ""
    }
    let dev_noise = is_dev_name(p.name) || is_dev_summary(p.summary)
    let system_component = is_system_component(p.name)
    out.push({ ..p, commands: cmds, repo, dev_noise, system_component, })
  }
  out.sort_by(fn(a, b) { b.install_time.compare(a.install_time) })
  out
}

///|
async fn executable_file(path : String) -> Bool {
  try {
    let kind = @fs.kind(path, follow_symlink=true)
    match kind {
      Regular => @fs.can_execute(path)
      _ => false
    }
  } catch {
    _ => false
  }
}

///|
async fn scan_rpm(
  reasons : Map[String, String],
  base : Map[String, Unit],
  base_found : Bool,
) -> Array[Package] {
  let out = @async.with_timeout(120_000, async fn() {
    run_cmd("rpm", ["-qa", "--qf", RPM_QUERY_FORMAT])
  })
  parse_rpm(out, reasons, base, base_found, executable_file)
}

///|
async fn parse_rpm(
  input : String,
  reasons : Map[String, String],
  base : Map[String, Unit],
  base_found : Bool,
  executable : async (String) -> Bool,
) -> Array[Package] {
  let out : Array[Package] = []
  let mut idx = -1
  for raw_line in input.split("\n") {
    let line = raw_line.trim_end(chars="\r").to_owned()
    if line.has_prefix("/") {
      if idx >= 0 {
        let sep = match line.find("\t") {
          Some(i) => i
          None => raise DnfError("rpm: invalid file mode record \"\{line}\"")
        }
        let path = line[:sep].to_owned()
        let mode_text = line[sep + 1:].to_owned()
        let mode = parse_u64_dec(mode_text) catch {
          _ => raise DnfError("rpm: invalid file mode record \"\{line}\"")
        }
        let updated = add_file(out[idx], path, mode, executable)
        out[idx] = updated
      }
      continue
    }
    if !line.has_prefix("\u{01}") {
      continue
    }
    let body = line[1:].to_owned()
    let fields = split_n_tab(body, 7)
    if fields.length() != 7 {
      idx = -1
      continue
    }
    let key = "\{fields[0]}.\{fields[1]}"
    let mut reason = match reasons.get(key) {
      Some(r) => r
      None => ""
    }
    let tracked = reasons.contains(key)
    if !tracked &&
      base_found &&
      !base.contains(key) &&
      fields[0] != "gpg-pubkey" {
      reason = "Untracked"
    }
    if !is_user_reason(reason) && reason != "Untracked" {
      idx = -1
      continue
    }
    let size = parse_i64_dec(fields[3]) catch { _ => 0L }
    let installed = parse_i64_dec(fields[4]) catch { _ => 0L }
    out.push({
      name: fields[0],
      arch: fields[1],
      evr: fields[2],
      summary: fields[5],
      url: fields[6],
      size,
      install_time: installed,
      reason,
      commands: [],
      has_desktop: false,
      repo: "",
      from_base: base.contains(key),
      dev_noise: false,
      system_component: false,
    })
    idx = out.length() - 1
  }
  out
}

///|
fn parse_u64_dec(s : String) -> UInt64 raise DnfError {
  if s == "" {
    raise DnfError("empty uint64")
  }
  let mut v = 0UL
  for c in s {
    if c < '0' || c > '9' {
      raise DnfError("invalid digit")
    }
    v = v * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
  }
  v
}

///|
fn parse_i64_dec(s : String) -> Int64 raise DnfError {
  if s == "" {
    raise DnfError("empty int64")
  }
  let mut neg = false
  let mut start = 0
  if s.has_prefix("-") {
    neg = true
    start = 1
  }
  if start >= s.length() {
    raise DnfError("invalid int64")
  }
  let mut v = 0L
  for i = start; i < s.length(); i = i + 1 {
    let c = s[i]
    if c < '0' || c > '9' {
      raise DnfError("invalid digit")
    }
    v = v * 10L + (c.to_int() - '0'.to_int()).to_int64()
  }
  if neg {
    -v
  } else {
    v
  }
}

///|
fn split_n_tab(s : String, n : Int32) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  let mut count = 1
  for i, c in s {
    if count < n && c == '\t' {
      out.push(s[start:i].to_owned())
      start = i + 1
      count = count + 1
    }
  }
  out.push(s[start:].to_owned())
  out
}

///|
async fn add_file(
  p : Package,
  path : String,
  mode : UInt64,
  executable : async (String) -> Bool,
) -> Package {
  let has_desktop = if !p.has_desktop &&
    path.has_suffix(".desktop") &&
    path.contains("/share/applications/") {
    true
  } else {
    p.has_desktop
  }
  if !is_bin_path(path) {
    if has_desktop != p.has_desktop {
      return { ..p, has_desktop, }
    }
    return p
  }
  let file_type = 0o170000UL
  let regular_executable = (mode & file_type) == 0o100000UL &&
    (mode & 0o111UL) != 0UL
  let check_installed = (mode & file_type) == 0o120000UL ||
    ((mode & file_type) == 0o100000UL && !regular_executable)
  let installed_executable = check_installed && executable(path)
  if regular_executable || installed_executable {
    let base_name = match path.rev_find("/") {
      Some(i) => path[i + 1:].to_owned()
      None => path
    }
    let cmds = p.commands.copy()
    cmds.push(base_name)
    return { ..p, has_desktop, commands: cmds, }
  }
  if has_desktop != p.has_desktop {
    return { ..p, has_desktop, }
  }
  p
}
