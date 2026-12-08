///|
/// Package is one user-installed rpm reduced to what DNFscope needs.
#derive(Eq, @debug.Debug)
pub(all) struct Package {
  name : String
  arch : String
  evr : String
  summary : String
  url : String
  size : Int64
  install_time : Int64
  reason : String
  commands : Array[String]
  has_desktop : Bool
  mut repo : String
  from_base : Bool
  mut dev_noise : Bool
  mut system_component : Bool
}

///|
pub fn Package::default() -> Package {
  {
    name: "",
    arch: "",
    evr: "",
    summary: "",
    url: "",
    size: 0L,
    install_time: 0L,
    reason: "",
    commands: [],
    has_desktop: false,
    repo: "",
    from_base: false,
    dev_noise: false,
    system_component: false,
  }
}

///|
/// KindLabel returns the display category for the package: "app", "cli", or "pkg".
pub fn Package::kind_label(self : Package) -> String {
  if self.has_desktop {
    "app"
  } else if self.commands.length() > 0 {
    "cli"
  } else {
    "pkg"
  }
}

///|
/// Key returns the name.arch identifier used in libdnf5 state and dependency caches.
pub fn Package::key(self : Package) -> String {
  "\{self.name}.\{self.arch}"
}

///|
/// RepoKey returns the name.arch|EVR key used to match installed repository origins.
pub fn Package::repo_key(self : Package) -> String {
  "\{self.name}.\{self.arch}|\{self.evr}"
}

///|
pub impl ToJson for Package with fn to_json(self) {
  let obj : Map[String, Json] = {
    "name": Json::string(self.name),
    "arch": Json::string(self.arch),
    "evr": Json::string(self.evr),
    "summary": Json::string(self.summary),
    "url": Json::string(self.url),
    "size": Json::number(self.size.to_double()),
    "install_time": Json::number(self.install_time.to_double()),
    "reason": Json::string(self.reason),
    "has_desktop": Json::boolean(self.has_desktop),
    "from_base": Json::boolean(self.from_base),
    "dev_noise": Json::boolean(self.dev_noise),
    "system_component": Json::boolean(self.system_component),
  }
  if self.commands.length() > 0 {
    obj["commands"] = Json::array(self.commands.map(Json::string))
  }
  if self.repo != "" {
    obj["repo"] = Json::string(self.repo)
  }
  Json::object(obj)
}

///|
pub impl @json.FromJson for Package with fn from_json(json, path) {
  match json {
    Object(obj) => {
      let name : String = match obj.get("name") {
        Some(v) => @json.from_json(v, path=path.add_key("name"))
        None => ""
      }
      let arch : String = match obj.get("arch") {
        Some(v) => @json.from_json(v, path=path.add_key("arch"))
        None => ""
      }
      let evr : String = match obj.get("evr") {
        Some(v) => @json.from_json(v, path=path.add_key("evr"))
        None => ""
      }
      let summary : String = match obj.get("summary") {
        Some(v) => @json.from_json(v, path=path.add_key("summary"))
        None => ""
      }
      let url : String = match obj.get("url") {
        Some(v) => @json.from_json(v, path=path.add_key("url"))
        None => ""
      }
      let size : Int64 = match obj.get("size") {
        Some(Number(n, ..)) => n.to_int64()
        Some(v) => @json.from_json(v, path=path.add_key("size"))
        None => 0L
      }
      let install_time : Int64 = match obj.get("install_time") {
        Some(Number(n, ..)) => n.to_int64()
        Some(v) => @json.from_json(v, path=path.add_key("install_time"))
        None => 0L
      }
      let reason : String = match obj.get("reason") {
        Some(v) => @json.from_json(v, path=path.add_key("reason"))
        None => ""
      }
      let commands : Array[String] = match obj.get("commands") {
        Some(Null) | None => []
        Some(v) => @json.from_json(v, path=path.add_key("commands"))
      }
      let has_desktop : Bool = match obj.get("has_desktop") {
        Some(v) => @json.from_json(v, path=path.add_key("has_desktop"))
        None => false
      }
      let repo : String = match obj.get("repo") {
        Some(v) => @json.from_json(v, path=path.add_key("repo"))
        None => ""
      }
      let from_base : Bool = match obj.get("from_base") {
        Some(v) => @json.from_json(v, path=path.add_key("from_base"))
        None => false
      }
      let dev_noise : Bool = match obj.get("dev_noise") {
        Some(v) => @json.from_json(v, path=path.add_key("dev_noise"))
        None => false
      }
      let system_component : Bool = match obj.get("system_component") {
        Some(v) => @json.from_json(v, path=path.add_key("system_component"))
        None => false
      }
      {
        name,
        arch,
        evr,
        summary,
        url,
        size,
        install_time,
        reason,
        commands,
        has_desktop,
        repo,
        from_base,
        dev_noise,
        system_component,
      }
    }
    _ => raise @json.JsonDecodeError((path, "Package: expected object"))
  }
}
