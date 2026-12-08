///|
/// SHA-256 of an empty rpmdb, stored as rpmdb_version_begin by the very
/// first dnf5 transaction on a fresh install.
const EMPTY_RPMDB : String = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

///|
priv struct HistPkg {
  nevra : String
  action : String
}

///|
priv struct HistInfo {
  id : Int32
  description : String
  rpmdb_begin : String
  status : String
  packages : Array[HistPkg]
}

///|
impl @json.FromJson for HistPkg with fn from_json(json, path) {
  match json {
    Object(obj) => {
      let nevra : String = match obj.get("nevra") {
        Some(v) => @json.from_json(v, path=path.add_key("nevra"))
        None => ""
      }
      let action : String = match obj.get("action") {
        Some(v) => @json.from_json(v, path=path.add_key("action"))
        None => ""
      }
      { nevra, action, }
    }
    _ => raise @json.JsonDecodeError((path, "HistPkg: expected object"))
  }
}

///|
impl @json.FromJson for HistInfo with fn from_json(json, path) {
  match json {
    Object(obj) => {
      let id : Int32 = match obj.get("id") {
        Some(v) => @json.from_json(v, path=path.add_key("id"))
        None => 0
      }
      let description : String = match obj.get("description") {
        Some(v) => @json.from_json(v, path=path.add_key("description"))
        None => ""
      }
      let rpmdb_begin : String = match obj.get("rpmdb_version_begin") {
        Some(v) => @json.from_json(v, path=path.add_key("rpmdb_version_begin"))
        None => ""
      }
      let status : String = match obj.get("status") {
        Some(v) => @json.from_json(v, path=path.add_key("status"))
        None => ""
      }
      let packages : Array[HistPkg] = match obj.get("packages") {
        Some(Null) | None => []
        Some(v) => @json.from_json(v, path=path.add_key("packages"))
      }
      { id, description, rpmdb_begin, status, packages, }
    }
    _ => raise @json.JsonDecodeError((path, "HistInfo: expected object"))
  }
}

///|
/// LoadBaseNames returns the name.arch keys installed by the base image
/// transactions.
pub async fn load_base_names() -> (Map[String, Unit], Bool) {
  let out = run_cmd("dnf5", ["history", "list", "--json"])
  let json = @json.parse(out)
  let ids : Array[Int32] = match json {
    Array(items) => {
      let arr : Array[Int32] = []
      for item in items {
        match item {
          Object(obj) =>
            match obj.get("id") {
              Some(v) => {
                let id : Int32 = @json.from_json(v)
                arr.push(id)
              }
              None => ()
            }
          _ => ()
        }
      }
      arr
    }
    _ => raise DnfError("dnf5 history list: expected array")
  }
  if ids.length() == 0 {
    return (Map([]), false)
  }
  ids.sort()
  let first = history_info(ids[0])
  if first.rpmdb_begin != EMPTY_RPMDB || first.status != "Ok" {
    return (Map([]), false)
  }
  let base : Map[String, Unit] = Map([])
  add_base_names(base, first)
  let mut i = 1
  while i < ids.length() && i <= 3 && ids[i] == ids[i - 1] + 1 {
    let info = history_info(ids[i])
    if !is_image_build(info.description) {
      break
    }
    if info.status != "Ok" {
      raise DnfError(
        "image transaction \{info.id} has status \"\{info.status}\"",
      )
    }
    add_base_names(base, info)
    i = i + 1
  }
  (base, true)
}

///|
async fn history_info(id : Int32) -> HistInfo {
  let out = run_cmd("dnf5", ["history", "info", id.to_string(), "--json"])
  let json = @json.parse(out)
  let infos : Array[HistInfo] = @json.from_json(json)
  if infos.length() != 1 || infos[0].id != id {
    raise DnfError("dnf5 history info \{id}: unexpected result")
  }
  infos[0]
}

///|
fn split_fields(s : String) -> Array[String] {
  let out : Array[String] = []
  let buf = StringBuilder()
  for ch in s {
    if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      if !buf.is_empty() {
        out.push(buf.to_string())
        buf.reset()
      }
    } else {
      buf.write_char(ch)
    }
  }
  if !buf.is_empty() {
    out.push(buf.to_string())
  }
  out
}

///|
/// Match image-builder options, not package names such as anaconda or installer.
fn is_image_build(description : String) -> Bool {
  let args = split_fields(description)
  for i, arg in args {
    if arg == "--" {
      break
    }
    if arg.has_prefix("--installroot=") &&
      arg.length() > "--installroot=".length() {
      return true
    }
    if arg == "--installroot" &&
      i + 1 < args.length() &&
      !args[i + 1].has_prefix("-") {
      return true
    }
    let mut config = ""
    if arg.has_prefix("--config=") {
      config = arg[9:].to_owned()
    } else if (arg == "--config" || arg == "-c") && i + 1 < args.length() {
      config = args[i + 1]
    }
    if config != "" {
      let trimmed = config.trim(chars="\"'").to_owned()
      let base_name = match trimmed.rev_find("/") {
        Some(idx) => trimmed[idx + 1:].to_owned()
        None => trimmed
      }
      if base_name == "kiwi_dnf5.config" {
        return true
      }
    }
  }
  false
}

///|
fn add_base_names(base : Map[String, Unit], info : HistInfo) -> Unit {
  for p in info.packages {
    if p.action == "Remove" || p.action == "Replaced" {
      base.remove(nevra_key(p.nevra))
    }
  }
  for p in info.packages {
    match p.action {
      "Install" | "Upgrade" | "Downgrade" | "Reinstall" => {
        let key = nevra_key(p.nevra)
        if key != "" {
          base[key] = ()
        }
      }
      _ => ()
    }
  }
}

///|
fn is_valid_pkg_name_char(c : Char) -> Bool {
  (c >= 'A' && c <= 'Z') ||
  (c >= 'a' && c <= 'z') ||
  (c >= '0' && c <= '9') ||
  c == '+' ||
  c == '_' ||
  c == '.' ||
  c == '-'
}

///|
fn is_all_digits(s : String) -> Bool {
  if s == "" {
    return false
  }
  for c in s {
    if c < '0' || c > '9' {
      return false
    }
  }
  true
}

///|
/// Extract `name.arch` from a NEVRA string (`name-[epoch:]version-release.arch`).
fn nevra_key(nevra : String) -> String {
  let dot = match nevra.rev_find(".") {
    Some(i) => i
    None => return ""
  }
  let arch = nevra[dot + 1:].to_owned()
  if arch == "" {
    return ""
  }
  let nvr = nevra[:dot].to_owned()
  let rel_sep = match nvr.rev_find("-") {
    Some(i) => i
    None => return ""
  }
  let release = nvr[rel_sep + 1:].to_owned()
  if release == "" || release.contains(":") {
    return ""
  }
  let nv = nvr[:rel_sep].to_owned()
  let ver_sep = match nv.rev_find("-") {
    Some(i) => i
    None => return ""
  }
  let mut ver = nv[ver_sep + 1:].to_owned()
  if ver == "" {
    return ""
  }
  match ver.find(":") {
    Some(colon) => {
      let epoch = ver[:colon].to_owned()
      if !is_all_digits(epoch) {
        return ""
      }
      ver = ver[colon + 1:].to_owned()
      if ver == "" || ver.contains(":") {
        return ""
      }
    }
    None => ()
  }
  let name = nv[:ver_sep].to_owned()
  if name == "" {
    return ""
  }
  for c in name {
    if !is_valid_pkg_name_char(c) {
      return ""
    }
  }
  "\{name}.\{arch}"
}
