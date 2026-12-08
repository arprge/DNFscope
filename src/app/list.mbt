///|
pub async fn run_list(
  all? : Bool = false,
  kind? : @dnf.KindFilter = @dnf.KindFilter::KindAll,
  sort? : @dnf.SortMode = @dnf.SortMode::SortDate,
) -> Unit {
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

  let filters = @dnf.Filters::default()
  filters.all_user = all
  let sort_desc = sort == @dnf.SortMode::SortDate
  let (visible, _counts) = @dnf.filter_and_sort(
    pkgs,
    filters,
    kind,
    "",
    sort,
    sort_desc,
  )
  let out = StringBuilder()
  for p in visible {
    let cmds = p.commands.join(",")
    out.write_string(
      "\{p.kind_label()}\t\{p.name}\t\{cmds}\t\{human_size(p.size)}\t\{fmt_date(p.install_time)}\t\{p.summary}\n",
    )
  }
  @stdio.stdout.write(@utf8.encode(out.to_string())[:])
  let summary = "\{visible.length()} shown · \{pkgs.length()} user packages · base=\{base_found} · cache=\{from_cache}\n"
  @stdio.stderr.write(@utf8.encode(summary)[:])
}
