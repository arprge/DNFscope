///|
/// DependencyMode selects which dependency direction is displayed for a package.
#derive(Eq, @debug.Debug)
pub(all) enum DependencyMode {
  DepNone
  DepRequires
  DepRequiredBy
}

///|
pub fn DependencyMode::to_string(self : DependencyMode) -> String {
  match self {
    DepRequires => "requires"
    DepRequiredBy => "required by"
    DepNone => "none"
  }
}

///|
/// DependencyResult holds the parsed forward and reverse dependencies for one package.
#derive(Eq, @debug.Debug)
pub(all) struct DependencyResult {
  requires : Array[String]
  required_by : Array[String]
  err : String?
}

///|
/// LineCount returns the number of lines rendered for the given dependency mode.
pub fn DependencyResult::line_count(
  self : DependencyResult,
  mode : DependencyMode,
) -> Int32 {
  match mode {
    DepRequires => self.requires.length() + 1
    DepRequiredBy => self.required_by.length() + 1
    DepNone => 0
  }
}

///|
/// LoadDependencies reads the selected package's requires and reverse
/// dependencies.
pub async fn load_dependencies(p : Package) -> DependencyResult {
  let key = p.key()
  @async.with_timeout(15_000, async fn() {
    let out = run_cmd("rpm", ["-q", "--requires", key])
    let requires = parse_dependencies(out)
    let args : Array[String] = ["-q", "--whatrequires", p.name]
    if p.arch == "x86_64" || p.arch == "i686" {
      args.push("\{p.name}(x86-64)")
    }
    let reverse = run_cmd("rpm", args) catch { _ => "" }
    let required_by = parse_required_by(reverse, key)
    { requires, required_by, err: None, }
  }) catch {
    err =>
      { requires: [], required_by: [], err: Some("rpm requirements: \{err}"), }
  }
}

///|
fn parse_required_by(output : String, self_key : String) -> Array[String] {
  let seen : Map[String, Unit] = Map([])
  let dependents : Array[String] = []
  for raw_line in output.split("\n") {
    let line = raw_line.trim(chars=" \t\r\n").to_owned()
    if line == "" || line.has_prefix("no package requires ") {
      continue
    }
    let key = nevra_key(line)
    if key == "" || key == self_key {
      continue
    }
    if seen.contains(line) {
      continue
    }
    seen[line] = ()
    dependents.push(line)
  }
  dependents.sort()
  dependents
}

///|
fn parse_dependencies(output : String) -> Array[String] {
  let seen : Map[String, Unit] = Map([])
  let lines : Array[String] = []
  for raw_line in output.split("\n") {
    let line = raw_line.trim(chars=" \t\r\n").to_owned()
    if line == "" || line.has_prefix("rpmlib(") {
      continue
    }
    if seen.contains(line) {
      continue
    }
    seen[line] = ()
    lines.push(line)
  }
  lines.sort_by(fn(a, b) {
    let ra = dependency_rank(a)
    let rb = dependency_rank(b)
    if ra != rb {
      ra.compare(rb)
    } else {
      a.to_lower().compare(b.to_lower())
    }
  })
  lines
}

///|
fn dependency_rank(requirement : String) -> Int32 {
  let req = requirement.to_lower()
  if req.contains(".so") || req.contains("()") {
    2
  } else if req.has_prefix("/") || req.has_prefix("pkgconfig(") {
    1
  } else {
    0
  }
}
