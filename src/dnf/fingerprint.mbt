///|
/// Fingerprint computes a hash of libdnf5 state and the rpmdb (plus SQLite WALs)
/// so cache invalidation catches direct rpm transactions too.
pub async fn fingerprint() -> String {
  let out = run_cmd("rpm", ["--eval", "%{_dbpath}"])
  let db_dir = out.trim(chars=" \t\r\n").to_owned()
  if !db_dir.has_prefix("/") {
    raise DnfError("rpm returned invalid database path \"\{db_dir}\"")
  }
  fingerprint_dirs(LIBDNF_DIR, db_dir)
}

///|
async fn fingerprint_dirs(state_dir : String, db_dir : String) -> String {
  let h = Sha256::new()
  for name in ["system.toml", "packages.toml", "nevras.toml"] {
    let p = @path.Path(state_dir).join(@path.Path(name)).to_string()
    if !@fs.exists(p) {
      h.update_string("|\{p}:missing")
    } else {
      let b = @fs.read_binary(p)
      h.update_string("\{name}:\{b.length()}:")
      h.update(b)
    }
  }
  let paths : Array[String] = [
    @path.Path(state_dir)
    .join(@path.Path("transaction_history.sqlite"))
    .to_string(),
    @path.Path(state_dir)
    .join(@path.Path("transaction_history.sqlite-wal"))
    .to_string(),
  ]
  let mut db_found = false
  for name in ["rpmdb.sqlite", "Packages", "data.mdb"] {
    let p = @path.Path(db_dir).join(@path.Path(name)).to_string()
    if @fs.exists(p) {
      db_found = true
    }
    paths.push(p)
  }
  if !db_found {
    raise DnfError("no supported RPM database in \{db_dir}")
  }
  paths.push(
    @path.Path(db_dir).join(@path.Path("rpmdb.sqlite-wal")).to_string(),
  )
  for p in paths {
    if !@fs.exists(p) {
      h.update_string("|\{p}:missing")
      continue
    }
    let size = @fs.file_size(p)
    let mt = @fs.mtime(p)
    let ns = mt.sec() * 1_000_000_000L + mt.subsec_nanos().to_int64()
    h.update_string("|\{p}:\{size}:\{ns}")
  }
  h.finish_hex()
}
