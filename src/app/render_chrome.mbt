///|
fn Model::status_text(self : Model) -> (String, @term.Style) {
  let th = theme()
  let bg = th.mantle
  if self.err is Some(_) {
    ("scan failed", paint(th.red, bg))
  } else if self.loading {
    (
      spinner_frames[self.spin] + " scanning rpmdb…",
      paint(th.accent, bg),
    )
  } else if self.notice != "" {
    let color = if self.notice.has_prefix("copy failed:") ||
      self.notice == "nothing selected" ||
      self.notice == "repo lookup failed" {
      th.red
    } else {
      th.green
    }
    (self.notice, paint(color, bg).bold(true))
  } else if self.flash {
    ("\{self.all.length()} user packages · updated", paint(th.accent, bg).bold(true))
  } else {
    ("\{self.all.length()} user packages", paint(th.overlay1, bg))
  }
}

///|
fn Model::header_row(self : Model) -> String {
  let l = self.lay
  let th = theme()
  let bg = th.mantle
  let title = paint(th.accent, bg).bold(true).render("DNFscope")
  let tw = @term.ansi_width(title)
  let (info_raw, style) = self.status_text()

  let avail = l.term_w - 2
  let info = @term.ansi_truncate(info_raw, max_int(0, avail - tw - 1), "…")
  let gap = max_int(1, avail - tw - @term.ansi_width(info))
  let line = canvas(bg).render(" ") +
    title +
    canvas(bg).render(repeat_str(" ", gap)) +
    style.render(info) +
    canvas(bg).render(" ")
  fit_line(line, l.term_w, bg)
}

///|
fn Model::search_row(self : Model) -> String {
  let l = self.lay
  let th = theme()
  let bg = th.surface0
  let inner_w = l.term_w - 4

  let mut left = if self.searching {
    let caret = if self.caret_on { th.accent } else { th.overlay0 }
    paint(th.accent, bg).bold(true).render("/  ") +
    paint(th.text, bg).render(self.query) +
    paint(caret, bg).render("▏")
  } else if self.query != "" {
    paint(th.accent, bg).bold(true).render("/  ") +
    paint(th.text, bg).render(self.query)
  } else {
    paint(th.overlay1, bg).render("/  Search packages, commands, summaries")
  }

  let right = if self.query != "" {
    let word = if self.visible.length() == 1 { "match" } else { "matches" }
    "\{self.visible.length()} \{word}"
  } else {
    ""
  }
  let mut left_w = @term.ansi_width(left)
  let right_w = @term.ansi_width(right)
  let content_w = max_int(0, inner_w)
  if right_w > 0 {
    left = @term.ansi_truncate(left, max_int(0, content_w - right_w - 2), "…")
    left_w = @term.ansi_width(left)
  }
  let mut content = paint(th.surface1, bg).render(" ") + left
  if right_w > 0 {
    let gap = max_int(1, content_w - 1 - left_w - right_w)
    content = content +
      canvas(bg).render(repeat_str(" ", gap)) +
      paint(th.subtext0, bg).render(right)
  }
  content = content +
    paint(th.surface1, bg).render(
      repeat_str(" ", max_int(0, content_w - @term.ansi_width(content))),
    )
  canvas(th.mantle).render(" ") +
  paint(th.surface1, bg).render("│") +
  content +
  paint(th.surface1, bg).render("│") +
  canvas(th.mantle).render(" ")
}

///|
fn tab_title(k : @dnf.KindFilter) -> String {
  match k {
    @dnf.KindFilter::KindAll => "All"
    @dnf.KindFilter::KindApp => "App"
    @dnf.KindFilter::KindCLI => "CLI"
    @dnf.KindFilter::KindPkg => "Pkg"
  }
}

///|
fn Model::tabs_row(self : Model) -> String {
  let l = self.lay
  let th = theme()
  let bg = th.mantle
  let segs : Array[String] = []
  for idx in 0..<@dnf.KIND_COUNT {
    let k = @dnf.KindFilter::from_index(idx)
    let lbl = k.label()
    let mut title = tab_title(k)
    if l.icons && k != @dnf.KindFilter::KindAll {
      title = kind_icon(lbl) + " " + title
    }
    let full_title = " \{title} \{self.counts[idx]} "
    if k == self.kind {
      segs.push(
        paint(th.accent, bg).render("▐") +
        paint(th.crust, th.accent).bold(true).render(full_title) +
        paint(th.accent, bg).render("▌"),
      )
    } else {
      segs.push(paint(th.subtext0, bg).render(" " + full_title + " "))
    }
  }
  let left = canvas(bg).render(" ") + segs.join("")

  let dir = if self.sort_desc { "↓" } else { "↑" }
  let right = canvas(bg).render(" ") +
    paint(th.overlay1, bg).render("sort ") +
    paint(th.text, bg).render("\{self.sort_mode.to_string()} \{dir}") +
    canvas(bg).render(" ")

  let gap = l.term_w - @term.ansi_width(left) - @term.ansi_width(right)
  if gap < 1 {
    return fit_line(left, l.term_w, bg)
  }
  left + canvas(bg).render(repeat_str(" ", gap)) + right
}

///|
fn Model::strip_row(self : Model) -> String {
  let l = self.lay
  let th = theme()
  let bg = th.mantle
  guard self.selected() is Some(p) else { return blank_line(l.term_w) }
  let line = " " +
    paint(th.text, bg).bold(true).render(p.name) +
    paint(th.overlay1, bg).render(" " + human_size(p.size) + " · ") +
    paint(th.subtext1, bg).render(p.summary)
  fit_line(line, l.term_w, bg)
}

///|
priv struct Hint {
  key : String
  desc : String
  on : Bool
}

///|
fn Model::footer_row(self : Model) -> String {
  let l = self.lay
  let th = theme()
  let bg = th.mantle

  let hints : Array[Hint] = if self.searching {
    [
      { key: "enter", desc: "keep", on: false },
      { key: "esc", desc: "clear", on: false },
      { key: "ctrl+u", desc: "wipe", on: false },
    ]
  } else if self.help {
    [
      { key: "any key", desc: "close", on: false },
      { key: "q", desc: "quit", on: false },
    ]
  } else {
    [
      { key: "/", desc: "search", on: false },
      { key: "tab", desc: "type", on: false },
      { key: "c", desc: "copy name", on: false },
      {
        key: "r",
        desc: "requires",
        on: self.deps_mode == @dnf.DependencyMode::DepRequires,
      },
      {
        key: "R",
        desc: "required by",
        on: self.deps_mode == @dnf.DependencyMode::DepRequiredBy,
      },
      { key: "?", desc: "help", on: false },
      { key: "s", desc: "sort", on: false },
      { key: "a", desc: "all", on: self.filters.all_user },
      { key: "b", desc: "base", on: self.filters.include_base },
      { key: "d", desc: "dev", on: self.filters.show_dev },
      { key: "o", desc: "origin", on: self.repo_source },
      { key: "i", desc: "icons", on: self.icons },
      { key: "q", desc: "quit", on: false },
    ]
  }

  let avail = l.term_w - 2
  let segs : Array[String] = []
  let mut used = 0
  for h in hints {
    let key_style = if h.on {
      paint(th.green, bg).bold(true)
    } else {
      paint(th.text, bg).bold(true)
    }
    let seg = canvas(bg).render(" ") +
      key_style.render(h.key) +
      paint(th.overlay1, bg).render(" " + h.desc + " ")
    let w = @term.ansi_width(seg)
    if used + w + max_int(0, segs.length() * 2) > avail {
      break
    }
    segs.push(seg)
    used += w
  }

  let buf = StringBuilder()
  let mut gap = 0
  let mut extra = 0
  if segs.length() > 1 {
    gap = (avail - used) / (segs.length() - 1)
    extra = (avail - used) % (segs.length() - 1)
  }
  for i in 0..<segs.length() {
    if i > 0 {
      let spaces = if i <= extra { gap + 1 } else { gap }
      buf.write_string(canvas(bg).render(repeat_str(" ", spaces)))
    }
    buf.write_string(segs[i])
  }
  fit_line(" " + buf.to_string(), l.term_w, bg)
}

///|
fn Model::help_panel(self : Model, h : Int) -> Array[String] {
  let l = self.lay
  let th = theme()
  let bg = th.base
  fn desc(s : String) -> String {
    paint(th.overlay1, bg).render(s)
  }
  fn row(k : String, d : String) -> String {
    " " + render_spans([cell(k, paint(th.text, bg).bold(true), 12)]) + desc(d)
  }

  let lines : Array[String] = [
    row("↑ ↓  j k", "move"),
    row("g  G", "top / bottom"),
    row("ctrl+u/d", "half page"),
    row("tab  ← →", "next / previous type"),
    row("1 2 3 4", "all / app / cli / pkg"),
    row("/", "search · esc clears"),
    row("s  S", "cycle sort · reverse"),
    row("c", "copy selected package name"),
    row("r", "requires in details · arrows scroll"),
    row("R", "required by in details · arrows scroll"),
    row("a", "include non-tool packages"),
    row("b", "include base image"),
    row("d", "include -devel / -doc"),
    row("o", "show package origin repository"),
    row("i", "toggle icons"),
    row("q", "quit"),
  ]
  if l.icons {
    lines.push("")
    lines.push(
      " " +
      paint(th.overlay0, bg).render("types       ") +
      paint(th.app, bg).render(icon_app) +
      desc(" app   ") +
      paint(th.cli, bg).render(icon_cli) +
      desc(" cli   ") +
      paint(th.pkg, bg).render(icon_pkg) +
      desc(" pkg"),
    )
  }
  panel("Keys", "", l.term_w, h, true, lines)
}
