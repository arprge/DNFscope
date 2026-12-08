///|
pub async fn run_list() -> Unit {
  let mut fp = ""
  let mut fp_ok = false
  let mut pkgs : Array[@dnf.Package] = []
  let mut base_found = false
  let mut from_cache = false

  try {
    fp = @dnf.fingerprint()
    fp_ok = true
  } catch {
    _ => fp_ok = false
  }

  let cf_opt : @dnf.CacheFile? = Some(@dnf.read_cache()) catch { _ => None }
  if cf_opt is Some(cf) && fp_ok && cf.fingerprint == fp {
    pkgs = cf.packages
    base_found = cf.base_found
    from_cache = true
  } else {
    let (built, bf, _) = @dnf.build_packages(false)
    pkgs = built
    base_found = bf
    if fp_ok {
      @dnf.save_cache(fp, base_found, pkgs) catch {
        _ => ()
      }
    }
  }

  let default_filters = @dnf.Filters::default()
  let mut shown = 0
  let out = StringBuilder()
  for p in pkgs {
    if !default_filters.allows(p) {
      continue
    }
    let cmds = p.commands.join(",")
    out.write_string(
      "\{p.kind_label()}\t\{p.name}\t\{cmds}\t\{human_size(p.size)}\t\{fmt_date(p.install_time)}\t\{p.summary}\n",
    )
    shown += 1
  }
  @stdio.stdout.write(@utf8.encode(out.to_string())[:])
  let summary = "\{shown} shown · \{pkgs.length()} user packages · base=\{base_found} · cache=\{from_cache}\n"
  @stdio.stderr.write(@utf8.encode(summary)[:])
}
