///|
const LIBDNF_DIR : String = "/usr/lib/sysimage/libdnf5"

///|
fn is_user_reason(r : String) -> Bool {
  r == "User" || r == "External User"
}

///|
/// LoadReasons reads the per-package install reason written by libdnf5.
/// libdnf5 writes "name.arch" = {reason = "User"} under [packages].
pub async fn load_reasons() -> Map[String, String] {
  let p = @path.Path(LIBDNF_DIR).join(@path.Path("packages.toml")).to_string()
  let text = @fs.read_text(p)
  parse_reasons(text)
}

///|
/// Parse `"<key>" = { reason = "<val>" [, ] } [#...]` without full regex engine.
fn parse_reason_line(line : String) -> (String, String)? {
  // Expect leading `"`
  if !line.has_prefix("\"") {
    return None
  }
  let rest1 = line[1:].to_owned()
  let q1 = match rest1.find("\"") {
    Some(i) => i
    None => return None
  }
  let key = rest1[:q1].to_owned()
  if key == "" || key.contains("\\") {
    return None
  }
  let after_key = rest1[q1 + 1:].trim(chars=" \t").to_owned()
  if !after_key.has_prefix("=") {
    return None
  }
  let after_eq = after_key[1:].trim(chars=" \t").to_owned()
  if !after_eq.has_prefix("{") {
    return None
  }
  let after_brace = after_eq[1:].trim(chars=" \t").to_owned()
  if !after_brace.has_prefix("reason") {
    return None
  }
  let after_reason = after_brace[6:].trim(chars=" \t").to_owned()
  if !after_reason.has_prefix("=") {
    return None
  }
  let after_eq2 = after_reason[1:].trim(chars=" \t").to_owned()
  if !after_eq2.has_prefix("\"") {
    return None
  }
  let rest2 = after_eq2[1:].to_owned()
  let q2 = match rest2.find("\"") {
    Some(i) => i
    None => return None
  }
  let reason = rest2[:q2].to_owned()
  if reason == "" || reason.contains("\\") {
    return None
  }
  let mut tail = rest2[q2 + 1:].trim(chars=" \t").to_owned()
  if tail.has_prefix(",") {
    tail = tail[1:].trim(chars=" \t").to_owned()
  }
  if !tail.has_prefix("}") {
    return None
  }
  let after_close = tail[1:].trim(chars=" \t").to_owned()
  if after_close != "" && !after_close.has_prefix("#") {
    return None
  }
  Some((key, reason))
}

///|
/// Parse libdnf5's generated TOML subset, not arbitrary TOML. Unsupported records
/// must fail rather than silently turning user packages into dependencies.
fn parse_reasons(text : String) -> Map[String, String] raise DnfError {
  let reasons : Map[String, String] = Map([])
  let mut in_packages = false
  let mut found_packages = false
  let mut line_no = 0
  for raw_line in text.split("\n") {
    line_no = line_no + 1
    let line = raw_line.trim(chars=" \t\r\n").to_owned()
    if line == "" || line.has_prefix("#") {
      continue
    }
    if line.has_prefix("[") {
      let section = match line.find("#") {
        Some(i) => line[:i].trim(chars=" \t").to_owned()
        None => line
      }
      in_packages = section == "[packages]"
      found_packages = found_packages || in_packages
      continue
    }
    if !in_packages {
      continue
    }
    match parse_reason_line(line) {
      None =>
        raise DnfError(
          "packages.toml line \{line_no}: unsupported package reason record",
        )
      Some((key, reason)) => {
        if reasons.contains(key) {
          raise DnfError(
            "packages.toml line \{line_no}: duplicate package \"\{key}\"",
          )
        }
        reasons[key] = reason
      }
    }
  }
  if !found_packages {
    raise DnfError("packages.toml: missing [packages] table")
  }
  reasons
}
