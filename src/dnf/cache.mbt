///|
/// CacheSchema must be bumped when derived detection rules change, even if the JSON shape does not.
pub const CACHE_SCHEMA : Int32 = 5

///|
/// CacheFile is the on-disk JSON representation of scanned packages.
#derive(Eq, @debug.Debug)
pub(all) struct CacheFile {
  schema : Int32
  fingerprint : String
  base_found : Bool
  packages : Array[Package]
}

///|
pub impl ToJson for CacheFile with fn to_json(self) {
  Json::object({
    "schema": Json::number(self.schema.to_double()),
    "fingerprint": Json::string(self.fingerprint),
    "base_found": Json::boolean(self.base_found),
    "packages": Json::array(self.packages.map(ToJson::to_json)),
  })
}

///|
pub impl @json.FromJson for CacheFile with fn from_json(json, path) {
  match json {
    Object(obj) => {
      let schema : Int32 = match obj.get("schema") {
        Some(v) => @json.from_json(v, path=path.add_key("schema"))
        None => 0
      }
      let fingerprint : String = match obj.get("fingerprint") {
        Some(v) => @json.from_json(v, path=path.add_key("fingerprint"))
        None => ""
      }
      let base_found : Bool = match obj.get("base_found") {
        Some(v) => @json.from_json(v, path=path.add_key("base_found"))
        None => false
      }
      let packages : Array[Package] = match obj.get("packages") {
        Some(Null) | None => []
        Some(v) => @json.from_json(v, path=path.add_key("packages"))
      }
      { schema, fingerprint, base_found, packages, }
    }
    _ => raise @json.JsonDecodeError((path, "CacheFile: expected object"))
  }
}

///|
fn user_cache_dir() -> String raise DnfError {
  match @env.get_env_var("XDG_CACHE_HOME") {
    Some(dir) if dir != "" => dir
    _ =>
      match @env.get_env_var("HOME") {
        Some(home) if home != "" => "\{home}/.cache"
        _ => raise DnfError("cannot determine user cache directory")
      }
  }
}

///|
fn cache_dir() -> String raise DnfError {
  @path.Path(user_cache_dir()).join(@path.Path("dnfscope")).to_string()
}

///|
fn cache_path() -> String raise DnfError {
  @path.Path(cache_dir()).join(@path.Path("packages.json")).to_string()
}

///|
/// ReadCache loads and validates the cached package list.
pub async fn read_cache() -> CacheFile {
  let path = cache_path()
  let text = @fs.read_text(path)
  let json = @json.parse(text)
  let cf : CacheFile = @json.from_json(json)
  if cf.schema != CACHE_SCHEMA {
    raise DnfError("cache schema mismatch")
  }
  cf
}

///|
/// SaveCache stores the derived package list atomically; a failed write is
/// never fatal, the app just re-scans next time.
pub async fn save_cache(
  fp : String,
  base_found : Bool,
  pkgs : Array[Package],
) -> Unit {
  let path = cache_path()
  let dir = cache_dir()
  @fs.mkdir(dir, permission=0o755, recursive=true, allow_existing=true)
  let cf : CacheFile = {
    schema: CACHE_SCHEMA,
    fingerprint: fp,
    base_found,
    packages: pkgs,
  }
  let encoded = @json.ToJson::to_json(cf).stringify()
  let tmp = "\{path}.tmp"
  @fs.write_text(tmp, encoded, create_mode=CreateOrTruncate, permission=0o644)
  @fs.rename(tmp, path, replace=true)
}
