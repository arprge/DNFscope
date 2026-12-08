///|
/// Filters hold the toggles exposed with a/b/d.
#derive(Eq, @debug.Debug)
pub(all) struct Filters {
  mut all_user : Bool
  mut include_base : Bool
  mut show_dev : Bool
}

///|
pub fn Filters::default() -> Filters {
  { all_user: false, include_base: false, show_dev: false, }
}

///|
/// Allows reports whether p passes the configured visibility filters.
pub fn Filters::allows(self : Filters, p : Package) -> Bool {
  if !self.include_base && p.from_base {
    return false
  }
  if !self.show_dev && p.dev_noise {
    return false
  }
  if !self.all_user && p.system_component {
    return false
  }
  if !self.all_user && !p.has_desktop && p.commands.length() == 0 {
    return false
  }
  true
}

///|
/// SortMode selects the field used to order visible packages.
#derive(Eq, @debug.Debug)
pub(all) enum SortMode {
  SortDate
  SortName
  SortSize
  SortType
}

///|
pub fn SortMode::to_string(self : SortMode) -> String {
  match self {
    SortName => "name"
    SortSize => "size"
    SortType => "type"
    SortDate => "date"
  }
}

///|
/// Next advances to the next sort mode, wrapping around.
pub fn SortMode::next(self : SortMode) -> SortMode {
  match self {
    SortDate => SortName
    SortName => SortSize
    SortSize => SortType
    SortType => SortDate
  }
}

///|
/// KindFilter is the type tab: all, apps, cli tools or everything else.
#derive(Eq, @debug.Debug)
pub(all) enum KindFilter {
  KindAll
  KindApp
  KindCLI
  KindPkg
}

///|
pub const KIND_COUNT : Int32 = 4

///|
pub fn KindFilter::index(self : KindFilter) -> Int32 {
  match self {
    KindAll => 0
    KindApp => 1
    KindCLI => 2
    KindPkg => 3
  }
}

///|
pub fn KindFilter::from_index(idx : Int32) -> KindFilter {
  let m = (idx % KIND_COUNT + KIND_COUNT) % KIND_COUNT
  match m {
    1 => KindApp
    2 => KindCLI
    3 => KindPkg
    _ => KindAll
  }
}

///|
/// Next steps through kind tabs by delta, wrapping around.
pub fn KindFilter::next(self : KindFilter, delta : Int32) -> KindFilter {
  KindFilter::from_index(self.index() + delta)
}

///|
/// Label returns the lowercase name of the kind tab.
pub fn KindFilter::label(self : KindFilter) -> String {
  match self {
    KindApp => "app"
    KindCLI => "cli"
    KindPkg => "pkg"
    KindAll => "all"
  }
}

///|
/// KindOf returns the KindFilter bucket for p.
pub fn kind_of(p : Package) -> KindFilter {
  match p.kind_label() {
    "app" => KindApp
    "cli" => KindCLI
    _ => KindPkg
  }
}

///|
/// Matches reports whether p matches the pre-lowercased search query q.
pub fn matches(p : Package, q : String) -> Bool {
  if p.name.to_lower().contains(q) ||
    p.summary.to_lower().contains(q) ||
    p.repo.to_lower().contains(q) {
    return true
  }
  for c in p.commands {
    if c.to_lower().contains(q) {
      return true
    }
  }
  false
}

///|
fn cmp_package(a : Package, b : Package, mode : SortMode, desc : Bool) -> Int32 {
  let c = match mode {
    SortName => a.name.compare(b.name)
    SortSize => a.size.compare(b.size)
    SortType => {
      let tc = a.kind_label().compare(b.kind_label())
      if tc == 0 {
        a.name.compare(b.name)
      } else {
        tc
      }
    }
    SortDate => a.install_time.compare(b.install_time)
  }
  if desc {
    -c
  } else {
    c
  }
}

///|
/// ComparePackages orders two packages according to mode and direction.
pub fn compare_packages(
  a : Package,
  b : Package,
  mode : SortMode,
  desc : Bool,
) -> Bool {
  cmp_package(a, b, mode, desc) < 0
}

///|
/// FilterAndSort returns the filtered, sorted package slice and per-kind counts
/// computed before the kind tab is applied.
pub fn filter_and_sort(
  all : Array[Package],
  filters : Filters,
  kind : KindFilter,
  query : String,
  sort_mode : SortMode,
  sort_desc : Bool,
) -> (Array[Package], FixedArray[Int32]) {
  let q = query.trim(chars=" \t\r\n").to_owned().to_lower()
  let visible : Array[Package] = []
  let counts : FixedArray[Int32] = FixedArray::make(KIND_COUNT, 0)
  for p in all {
    if !filters.allows(p) {
      continue
    }
    if q != "" && !matches(p, q) {
      continue
    }
    let k = kind_of(p)
    counts[0] = counts[0] + 1
    let ki = k.index()
    counts[ki] = counts[ki] + 1
    if kind != KindAll && kind != k {
      continue
    }
    visible.push(p)
  }
  // Array::sort_by in MoonBit is TimSort/merge-based (stable).
  visible.sort_by(fn(a, b) { cmp_package(a, b, sort_mode, sort_desc) })
  (visible, counts)
}
