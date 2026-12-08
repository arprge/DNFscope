///|
pub fn Model::update(self : Model, msg : Msg) -> Array[Cmd] {
  match msg {
    Msg::WindowSize(w, h) => {
      self.resize(w, h)
      []
    }
    Msg::Mouse(m) => self.handle_mouse(m)
    Msg::Key(k) => self.handle_key(k)
    Msg::SpinnerTick => {
      if !self.loading {
        return []
      }
      self.spin = (self.spin + 1) % spinner_frames.length()
      [Cmd::SpinnerTick]
    }
    Msg::BlinkTick => {
      if !self.searching {
        self.caret_on = false
        return []
      }
      self.caret_on = !self.caret_on
      [Cmd::BlinkTick]
    }
    Msg::FlashTick => {
      self.flash = false
      []
    }
    Msg::CopyDone(name, err) =>
      match err {
        Some(e) => self.set_notice("copy failed: " + e)
        None => self.set_notice("copied " + name)
      }
    Msg::ClearNotice(text) => {
      if self.notice == text {
        self.notice = ""
      }
      []
    }
    Msg::DepsDone(key, gen, result) => {
      if gen != self.deps_gen || self.deps_loading != key {
        return []
      }
      self.deps_loading = ""
      guard self.selected() is Some(p) && p.key() == key else { return [] }
      self.deps.set(key, result)
      []
    }
    Msg::ScanDone(pkgs, fp, base_found, with_repos, cached, err) => {
      self.loading = false
      if err is Some(_) {
        self.err = err
        return []
      }
      if cached {
        if self.repo_source && !with_repos {
          self.repo_loading = true
          self.repo_loaded = false
          self.repo_failed = false
          return [Cmd::LoadRepos(self.all, self.scan_gen)]
        }
        return []
      }
      self.err = None
      self.scan_gen += 1
      self.deps_gen += 1
      self.deps_loading = ""
      self.deps.clear()
      self.all = pkgs
      self.fp = fp
      self.base_found = base_found
      self.repo_loaded = with_repos
      self.repo_loading = false
      self.repo_failed = false
      self.rebuild_rows()
      self.flash = true
      let cmds : Array[Cmd] = [Cmd::FlashTick]
      if self.repo_source && !with_repos {
        self.repo_loading = true
        cmds.push(Cmd::LoadRepos(self.all, self.scan_gen))
      }
      cmds
    }
    Msg::RepoDone(pkgs, repos, gen, err) => {
      if gen != self.scan_gen {
        return []
      }
      self.repo_loading = false
      if !self.repo_source {
        return []
      }
      if err is Some(_) {
        self.repo_loaded = false
        self.repo_failed = true
        return self.set_notice("repo lookup failed")
      }
      self.repo_failed = false
      self.repo_loaded = true
      for p in pkgs {
        p.repo = repos.get(p.repo_key()).unwrap_or("")
      }
      self.all = pkgs
      self.rebuild_rows()
      if self.fp != "" {
        return [Cmd::SaveCache(self.fp, self.base_found, self.all)]
      }
      []
    }
  }
}

///|
fn Model::set_notice(self : Model, text : String) -> Array[Cmd] {
  self.notice = text
  [Cmd::NoticeTimer(text)]
}

///|
fn Model::scroll_or_deps(
  self : Model,
  list_delta : Int,
  deps_delta : Int,
) -> Unit {
  if self.deps_mode != @dnf.DependencyMode::DepNone {
    self.move_dependencies(deps_delta)
  } else {
    self.move_cursor(list_delta)
  }
}

///|
fn Model::jump_or_deps(self : Model, end : Bool) -> Unit {
  if self.deps_mode != @dnf.DependencyMode::DepNone {
    self.jump_dependencies(end)
    return
  }
  if end {
    self.jump(self.visible.length() - 1)
  } else {
    self.jump(0)
  }
}

///|
fn Model::toggle_dependencies(
  self : Model,
  mode : @dnf.DependencyMode,
) -> Array[Cmd] {
  guard self.selected() is Some(p) else { return [] }
  let key = p.key()
  if self.deps_mode == mode {
    self.deps_mode = @dnf.DependencyMode::DepNone
    self.deps_offset = 0
    return []
  }
  self.deps_mode = mode
  self.deps_offset = 0
  if self.deps.contains(key) || self.deps_loading == key {
    return []
  }
  self.deps_gen += 1
  self.deps_loading = key
  [Cmd::LoadDeps(p, self.deps_gen)]
}

///|
pub fn Model::handle_mouse(
  self : Model,
  msg : @term.MouseEvent,
) -> Array[Cmd] {
  if self.help || self.searching {
    return []
  }
  if msg.button == @term.MouseButton::WheelUp ||
    msg.button == @term.MouseButton::WheelDown {
    let delta = if msg.button == @term.MouseButton::WheelUp { -1 } else { 1 }
    if self.deps_mode != @dnf.DependencyMode::DepNone &&
      self.focused == Pane::PaneDetails {
      self.move_dependencies(delta)
    } else {
      self.move_cursor(delta)
    }
    return []
  }
  if msg.action == @term.MouseAction::Release {
    self.dragging = false
    self.drag_mode = DragMode::DragNone
    return []
  }
  if msg.action == @term.MouseAction::Motion && self.dragging {
    match self.drag_mode {
      DragMode::DragSplitWidth => self.split_w = self.width - msg.x
      DragMode::DragStackHeight =>
        self.stack_detail_h = self.lay.avail - (msg.y - self.content_start_y())
      DragMode::DragOverviewHeight =>
        self.overview_h = self.lay.avail - (msg.y - self.content_start_y())
      DragMode::DragNone => ()
    }
    self.resize(self.width, self.height)
    return []
  }
  if msg.action != @term.MouseAction::Press ||
    msg.button != @term.MouseButton::Left {
    return []
  }

  match self.lay.mode {
    LayoutMode::ModeSplit => {
      let boundary_y = self.content_start_y() + self.lay.det_h
      if self.lay.ov_h > 0 &&
        msg.x >= self.lay.list_w &&
        abs_int(msg.y - boundary_y) <= 1 {
        self.dragging = true
        self.drag_mode = DragMode::DragOverviewHeight
        return []
      }
      if abs_int(msg.x - self.lay.list_w) <= 1 {
        self.dragging = true
        self.drag_mode = DragMode::DragSplitWidth
        return []
      }
      if msg.x < self.lay.list_w {
        self.focused = Pane::PaneList
      } else {
        self.focused = Pane::PaneDetails
        return self.toggle_dependencies(@dnf.DependencyMode::DepRequires)
      }
    }
    LayoutMode::ModeStack => {
      let boundary_y = self.content_start_y() + self.lay.list_h
      if abs_int(msg.y - boundary_y) <= 1 {
        self.dragging = true
        self.drag_mode = DragMode::DragStackHeight
        return []
      }
      if msg.y < boundary_y {
        self.focused = Pane::PaneList
      } else {
        self.focused = Pane::PaneDetails
        return self.toggle_dependencies(@dnf.DependencyMode::DepRequires)
      }
    }
    LayoutMode::ModeList => self.focused = Pane::PaneList
  }
  []
}

///|
pub fn Model::handle_key(self : Model, key : @term.Key) -> Array[Cmd] {
  if self.help {
    match key {
      @term.Key::Char('q') | @term.Key::CtrlC => return [Cmd::Quit]
      _ => {
        self.help = false
        return []
      }
    }
  }
  if self.searching {
    return self.update_search(key)
  }

  let deps_page = max_int(1, self.lay.det_h - 2)
  match key {
    @term.Key::Char('q') | @term.Key::CtrlC => return [Cmd::Quit]
    @term.Key::Char('c') =>
      match self.selected() {
        None => return self.set_notice("nothing selected")
        Some(p) => return [Cmd::CopyName(p.name)]
      }
    @term.Key::Char('r') =>
      return self.toggle_dependencies(@dnf.DependencyMode::DepRequires)
    @term.Key::Char('R') =>
      return self.toggle_dependencies(@dnf.DependencyMode::DepRequiredBy)
    @term.Key::Up | @term.Key::Char('k') => self.scroll_or_deps(-1, -1)
    @term.Key::Down | @term.Key::Char('j') => self.scroll_or_deps(1, 1)
    @term.Key::CtrlU =>
      self.scroll_or_deps(-max_int(1, self.lay.body_h / 2), -deps_page)
    @term.Key::CtrlD =>
      self.scroll_or_deps(max_int(1, self.lay.body_h / 2), deps_page)
    @term.Key::PgUp | @term.Key::CtrlB =>
      self.scroll_or_deps(-max_int(1, self.lay.body_h), -deps_page)
    @term.Key::PgDown | @term.Key::CtrlF =>
      self.scroll_or_deps(max_int(1, self.lay.body_h), deps_page)
    @term.Key::Char('g') => self.jump_or_deps(false)
    @term.Key::Char('G') => self.jump_or_deps(true)
    @term.Key::Tab | @term.Key::Right | @term.Key::Char('l') => {
      self.kind = self.kind.next(1)
      self.rebuild_rows()
    }
    @term.Key::ShiftTab | @term.Key::Left | @term.Key::Char('h') => {
      self.kind = self.kind.next(-1)
      self.rebuild_rows()
    }
    @term.Key::Char('1') => {
      self.kind = @dnf.KindFilter::from_index(0)
      self.rebuild_rows()
    }
    @term.Key::Char('2') => {
      self.kind = @dnf.KindFilter::from_index(1)
      self.rebuild_rows()
    }
    @term.Key::Char('3') => {
      self.kind = @dnf.KindFilter::from_index(2)
      self.rebuild_rows()
    }
    @term.Key::Char('4') => {
      self.kind = @dnf.KindFilter::from_index(3)
      self.rebuild_rows()
    }
    @term.Key::Char('/') => {
      self.searching = true
      self.caret_on = true
      self.query = ""
      self.rebuild_rows()
      return [Cmd::BlinkTick]
    }
    @term.Key::Esc =>
      if self.query != "" {
        self.query = ""
        self.rebuild_rows()
      }
    @term.Key::Char('s') => {
      self.cycle_sort()
      self.rebuild_rows()
    }
    @term.Key::Char('S') => {
      self.sort_desc = !self.sort_desc
      self.rebuild_rows()
    }
    @term.Key::Char('a') => {
      self.filters.all_user = !self.filters.all_user
      self.rebuild_rows()
    }
    @term.Key::Char('b') => {
      self.filters.include_base = !self.filters.include_base
      self.rebuild_rows()
    }
    @term.Key::Char('d') => {
      self.filters.show_dev = !self.filters.show_dev
      self.rebuild_rows()
    }
    @term.Key::Char('o') => {
      self.repo_source = !self.repo_source
      self.repo_failed = false
      if !self.repo_source {
        self.repo_loading = false
        return []
      }
      self.repo_loaded = false
      self.repo_loading = true
      if self.all.length() > 0 {
        return [Cmd::LoadRepos(self.all, self.scan_gen)]
      }
      return []
    }
    @term.Key::Char('i') => {
      self.icons = !self.icons
      self.resize(self.width, self.height)
    }
    @term.Key::Char('?') => self.help = true
    _ => ()
  }
  []
}

///|
fn Model::update_search(self : Model, key : @term.Key) -> Array[Cmd] {
  match key {
    @term.Key::CtrlC => [Cmd::Quit]
    @term.Key::Esc => {
      self.searching = false
      self.caret_on = false
      self.query = ""
      self.rebuild_rows()
      []
    }
    @term.Key::Enter => {
      self.searching = false
      self.caret_on = false
      []
    }
    @term.Key::Backspace | @term.Key::CtrlH => {
      let chars = self.query.to_array()
      if chars.length() > 0 {
        let buf = StringBuilder()
        for i in 0..<(chars.length() - 1) {
          buf.write_char(chars[i])
        }
        self.query = buf.to_string()
        self.rebuild_rows()
      }
      []
    }
    @term.Key::CtrlU => {
      self.query = ""
      self.rebuild_rows()
      []
    }
    @term.Key::Char(ch) => {
      self.query = self.query + ch.to_string()
      self.rebuild_rows()
      []
    }
    _ => []
  }
}
