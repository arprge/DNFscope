///|
#derive(Eq, Debug)
pub(all) enum Pane {
  PaneList
  PaneDetails
}

///|
#derive(Eq, Debug)
pub(all) enum DragMode {
  DragNone
  DragSplitWidth
  DragStackHeight
  DragOverviewHeight
}

///|
pub(all) struct Model {
  mut all : Array[@dnf.Package]
  mut visible : Array[@dnf.Package]
  mut width : Int
  mut height : Int
  mut lay : Layout
  mut focused : Pane
  mut dragging : Bool
  mut drag_mode : DragMode
  mut split_w : Int
  mut stack_detail_h : Int
  mut overview_h : Int
  mut icons : Bool
  mut repo_source : Bool
  mut repo_loading : Bool
  mut repo_loaded : Bool
  mut repo_failed : Bool
  mut cursor : Int
  mut offset : Int
  mut query : String
  mut filters : @dnf.Filters
  mut sort_mode : @dnf.SortMode
  mut sort_desc : Bool
  mut kind : @dnf.KindFilter
  mut counts : FixedArray[Int]
  mut searching : Bool
  mut help : Bool
  mut loading : Bool
  mut base_found : Bool
  mut fp : String
  mut err : String?
  mut spin : Int
  mut caret_on : Bool
  mut flash : Bool
  mut notice : String
  mut deps_mode : @dnf.DependencyMode
  mut deps_loading : String
  mut deps_offset : Int
  mut scan_gen : Int
  mut deps_gen : Int
  deps : Map[String, @dnf.DependencyResult]
}

///|
pub fn base_model(icons : Bool) -> Model {
  let m : Model = {
    all: [],
    visible: [],
    width: 100,
    height: 30,
    lay: compute_layout(100, 30, icons, 0, 0, 0),
    focused: Pane::PaneList,
    dragging: false,
    drag_mode: DragMode::DragNone,
    split_w: 0,
    stack_detail_h: 0,
    overview_h: 0,
    icons,
    repo_source: false,
    repo_loading: false,
    repo_loaded: false,
    repo_failed: false,
    cursor: 0,
    offset: 0,
    query: "",
    filters: @dnf.Filters::default(),
    sort_mode: @dnf.SortMode::SortDate,
    sort_desc: true,
    kind: @dnf.KindFilter::KindAll,
    counts: FixedArray::make(@dnf.KIND_COUNT, 0),
    searching: false,
    help: false,
    loading: true,
    base_found: false,
    fp: "",
    err: None,
    spin: 0,
    caret_on: false,
    flash: false,
    notice: "",
    deps_mode: @dnf.DependencyMode::DepNone,
    deps_loading: "",
    deps_offset: 0,
    scan_gen: 0,
    deps_gen: 0,
    deps: {},
  }
  m.resize(100, 30)
  m
}

///|
pub async fn new_model(icons : Bool) -> Model {
  let m = base_model(icons)
  let cf_opt : @dnf.CacheFile? = Some(@dnf.read_cache()) catch { _ => None }
  if cf_opt is Some(cf) && cf.fingerprint != "" {
    m.all = cf.packages
    m.fp = cf.fingerprint
    m.base_found = cf.base_found
    m.loading = false
  }
  m.rebuild_rows()
  m
}

///|
pub fn Model::resize(self : Model, width : Int, height : Int) -> Unit {
  self.width = width
  self.height = height
  self.lay = compute_layout(
    width,
    height,
    self.icons,
    self.split_w,
    self.stack_detail_h,
    self.overview_h,
  )
  match self.lay.mode {
    LayoutMode::ModeSplit => self.split_w = self.lay.det_w
    LayoutMode::ModeStack => self.stack_detail_h = self.lay.det_h
    LayoutMode::ModeList => ()
  }
  self.clamp_scroll()
}

///|
pub fn Model::rebuild_rows(self : Model) -> Unit {
  let (vis, cnts) = @dnf.filter_and_sort(
    self.all,
    self.filters,
    self.kind,
    self.query,
    self.sort_mode,
    self.sort_desc,
  )
  self.visible = vis
  self.counts = cnts
  self.cursor = 0
  self.offset = 0
  self.clamp_scroll()
}

///|
pub fn Model::clamp_scroll(self : Model) -> Unit {
  let n = self.visible.length()
  if n == 0 {
    self.cursor = 0
    self.offset = 0
    return
  }
  if self.cursor < 0 {
    self.cursor = 0
  }
  if self.cursor >= n {
    self.cursor = n - 1
  }
  let body = max_int(1, self.lay.body_h)
  if self.cursor < self.offset {
    self.offset = self.cursor
  }
  if self.cursor >= self.offset + body {
    self.offset = self.cursor - body + 1
  }
  let max_offset = max_int(0, n - body)
  self.offset = clamp(self.offset, 0, max_offset)
}

///|
pub fn Model::move_cursor(self : Model, delta : Int) -> Unit {
  self.cursor += delta
  self.clamp_scroll()
}

///|
pub fn Model::move_dependencies(self : Model, delta : Int) -> Unit {
  guard self.selected() is Some(p) else { return }
  guard self.deps.get(p.key()) is Some(result) else { return }
  let page = max_int(1, self.lay.det_h - 2)
  let max_offset = max_int(0, result.line_count(self.deps_mode) - page)
  self.deps_offset = clamp(self.deps_offset + delta, 0, max_offset)
}

///|
pub fn Model::jump_dependencies(self : Model, end : Bool) -> Unit {
  if !end {
    self.deps_offset = 0
    return
  }
  guard self.selected() is Some(p) else { return }
  if self.deps.get(p.key()) is Some(result) {
    self.deps_offset = max_int(
      0,
      result.line_count(self.deps_mode) - max_int(1, self.lay.det_h - 2),
    )
  }
}

///|
pub fn Model::jump(self : Model, index : Int) -> Unit {
  self.cursor = index
  self.clamp_scroll()
}

///|
pub fn Model::selected(self : Model) -> @dnf.Package? {
  if self.cursor < 0 || self.cursor >= self.visible.length() {
    None
  } else {
    Some(self.visible[self.cursor])
  }
}

///|
pub fn Model::cycle_sort(self : Model) -> Unit {
  self.sort_mode = self.sort_mode.next()
  self.sort_desc = self.sort_mode == @dnf.SortMode::SortDate
}

///|
pub fn Model::content_start_y(self : Model) -> Int {
  1 +
  bool_int(self.lay.search_row) +
  bool_int(self.lay.tabs_row) +
  bool_int(self.lay.content_gap)
}
