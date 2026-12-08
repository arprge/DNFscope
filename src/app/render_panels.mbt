///|
fn Model::list_panel(self : Model, active : Bool) -> Array[String] {
  let l = self.lay
  let th = theme()
  let bg = th.base
  let inner = l.list_inner_w

  let body : Array[String] = []
  if self.visible.length() == 0 {
    let msg = if self.query != "" {
      "no match for “" + self.query + "”"
    } else {
      "no packages match"
    }
    for i in 0..<l.body_h {
      if i == l.body_h / 2 {
        body.push(centered(inner, msg, th.overlay1, bg))
      } else {
        body.push("")
      }
    }
  } else {
    for i in 0..<l.body_h {
      let idx = self.offset + i
      if idx >= self.visible.length() {
        break
      }
      body.push(self.package_row(idx))
    }
  }

  let pos = if self.visible.length() > 0 {
    "\{self.cursor + 1}/\{self.visible.length()}"
  } else {
    ""
  }
  panel("Packages", pos, l.list_w, l.list_h, active, body)
}

///|
fn Model::package_row(self : Model, idx : Int) -> String {
  let l = self.lay
  let th = theme()
  let p = self.visible[idx]
  let sel = idx == self.cursor
  let inner = l.list_inner_w

  let bg = if sel { th.surface0 } else { th.base }
  let (gutter, gutter_style) = if sel {
    ("▌", paint(th.accent, bg))
  } else {
    (" ", canvas(bg))
  }
  let mut name_style = if p.from_base {
    paint(th.overlay0, bg)
  } else {
    paint(th.text, bg)
  }
  if sel {
    name_style = name_style.bold(true)
  }

  let kl = p.kind_label()
  let (badge, badge_w) = if l.icons { (kind_icon(kl), 1) } else { (kl, 3) }

  let date_w = if l.show_date { 9 } else { 0 }
  let rest = inner - 1 - badge_w - 2 - 2 - date_w - 1
  let mut name_w = clamp(rest * 45 / 100, 6, 30)
  let mut cmd_w = rest - name_w
  if cmd_w < 0 {
    name_w = max_int(1, rest)
    cmd_w = 0
  }

  let mut cmds = p.commands.join(", ")
  if cmds == "" && kl == "app" {
    cmds = p.summary
  }

  let spans : Array[Span] = [
    cell(gutter, gutter_style, 1),
    cell(badge, paint(kind_color(kl), bg), badge_w),
    cell("  ", canvas(bg), 2),
    cell(p.name, name_style, name_w),
    cell("  ", canvas(bg), 2),
    cell(cmds, paint(th.subtext0, bg), cmd_w),
  ]
  if date_w > 0 {
    let now = @term.now_unix_secs()
    spans.push(rcell(rel_date(p.install_time, now), paint(th.overlay1, bg), date_w))
  }
  spans.push(cell("", canvas(bg), 1))

  let mut sum = 0
  for s in spans {
    sum += s.width
  }
  if sum < inner {
    spans.push(cell("", canvas(bg), inner - sum))
  }
  render_spans(spans)
}

///|
pub fn Model::detail_panel(
  self : Model,
  w : Int,
  h : Int,
  active : Bool,
) -> Array[String] {
  let th = theme()
  let bg = th.base
  let inner = w - 2
  guard self.selected() is Some(p) else {
    return panel(
      "Details",
      "",
      w,
      h,
      active,
      [centered(inner, "nothing selected", th.overlay0, bg)],
    )
  }
  let kl = p.kind_label()
  let accent = kind_color(kl)
  let head = " " +
    paint(th.text, bg).bold(true).render(p.name) +
    paint(th.overlay1, bg).render(" " + p.evr)
  let lines : Array[String] = [head]

  for ln in @term.ansi_wrap(p.summary, max_int(1, inner - 2)) {
    lines.push(" " + paint(th.subtext1, bg).render(ln))
    if lines.length() >= 4 {
      break
    }
  }
  lines.push("")

  let text = paint(th.subtext0, bg)
  let kind = if p.from_base { kl + " · base image" } else { kl }
  lines.push(kv("type", kind, paint(accent, bg), inner))
  let cmd = if p.commands.length() > 0 {
    p.commands.join(", ")
  } else {
    "—"
  }
  let now = @term.now_unix_secs()
  lines.push(kv("commands", cmd, text, inner))
  lines.push(kv("size", human_size(p.size), paint(th.peach, bg), inner))
  lines.push(
    kv(
      "installed",
      fmt_date(p.install_time) + " · " + rel_date(p.install_time, now),
      text,
      inner,
    ),
  )
  lines.push(kv("reason", p.reason + " · " + p.arch, text, inner))

  if self.repo_source {
    let repository = if self.repo_failed {
      "lookup failed"
    } else if self.repo_loading || !self.repo_loaded {
      "loading…"
    } else if p.repo == "" {
      "unknown"
    } else {
      p.repo
    }
    lines.push(kv("installed from", repository, text, inner))
  }
  if p.url != "" {
    lines.push(kv("url", p.url, paint(th.sapphire, bg), inner))
  }
  if self.deps_mode != @dnf.DependencyMode::DepNone {
    for ln in self.relationship_lines(p, inner, max_int(0, h - 2 - lines.length())) {
      lines.push(ln)
    }
  }
  panel("Details", "", w, h, active, lines)
}

///|
fn Model::relationship_lines(
  self : Model,
  p : @dnf.Package,
  _inner : Int,
  avail : Int,
) -> Array[String] {
  let th = theme()
  let bg = th.base
  let key = p.key()
  let requires_selected = self.deps_mode == @dnf.DependencyMode::DepRequires
  let (title, color, press_hint, arrow, row_color) = if requires_selected {
    ("▸ requires", th.accent, " (press r)", "→", th.text)
  } else {
    ("▸ required by", th.sapphire, " (press R)", "←", th.sapphire)
  }
  fn section_title(count : Int) -> String {
    " " + paint(color, bg).bold(true).render("\{title} (\{count})")
  }
  let loading_title = " " + paint(color, bg).bold(true).render(title)
  fn row(value : String, rc : @term.Color, ar : String) -> String {
    "  " + paint(rc, bg).render(ar) + " " + paint(th.subtext0, bg).render(value)
  }

  let relation_lines : Array[String] = []
  if self.deps_loading == key {
    relation_lines.push(loading_title)
    relation_lines.push("  " + paint(th.overlay0, bg).render("loading…"))
  } else if self.deps.get(key) is Some(result) {
    if result.err is Some(err_msg) {
      relation_lines.push(" " + paint(th.red, bg).render(err_msg))
    } else {
      let values = if requires_selected {
        result.requires
      } else {
        result.required_by
      }
      relation_lines.push(section_title(values.length()))
      if values.length() == 0 {
        relation_lines.push(row("none", th.overlay0, "─"))
      } else {
        for value in values {
          relation_lines.push(row(value, row_color, arrow))
        }
      }
    }
  } else {
    relation_lines.push(
      loading_title + paint(th.overlay0, bg).render(press_hint),
    )
  }

  let page = max_int(1, avail)
  let offset = clamp(self.deps_offset, 0, max_int(0, relation_lines.length() - page))
  let end = min_int(relation_lines.length(), offset + page)
  let out : Array[String] = []
  if offset > 0 {
    out.push("  " + paint(th.overlay0, bg).render("↑ \{offset} more above"))
  }
  for i in offset..<end {
    out.push(relation_lines[i])
  }
  if end < relation_lines.length() && out.length() < page {
    out.push(
      "  " +
      paint(th.overlay0, bg).render("↓ \{relation_lines.length() - end} more below"),
    )
  }
  out
}

///|
fn Model::overview_panel(self : Model, w : Int, h : Int) -> Array[String] {
  let th = theme()
  let bg = th.base
  let inner = w - 2
  let total = max_int(1, self.counts[0])

  let bar_w = inner - 11
  let lines : Array[String] = []
  for idx in 1..<@dnf.KIND_COUNT {
    let k = @dnf.KindFilter::from_index(idx)
    let n = self.counts[idx]
    let name = k.label()
    let icon = if self.lay.icons { kind_icon(name) + " " } else { "" }
    let label = " " + icon + name
    let bar = if bar_w >= 4 {
      smooth_bar(n, total, bar_w, kind_color(name))
    } else {
      ""
    }
    let count_str = if n < 10 {
      "  \{n}"
    } else if n < 100 {
      " \{n}"
    } else {
      "\{n}"
    }
    lines.push(
      render_spans([
        cell(label, paint(kind_color(name), bg), 6),
        cell(" ", canvas(bg), 1),
      ]) +
      bar +
      " " +
      paint(th.text, bg).render(count_str),
    )
  }

  let mut size = 0L
  let mut latest_name = ""
  let mut latest_time = 0L
  for p in self.visible {
    size += p.size
    if latest_name == "" || p.install_time > latest_time {
      latest_name = p.name
      latest_time = p.install_time
    }
  }
  lines.push(kv("size", human_size(size) + " shown", paint(th.peach, bg), inner))
  if latest_name != "" {
    let now = @term.now_unix_secs()
    lines.push(
      kv(
        "latest",
        latest_name + " · " + rel_date(latest_time, now),
        paint(th.subtext0, bg),
        inner,
      ),
    )
  }
  panel("Overview", "", w, h, false, lines)
}
