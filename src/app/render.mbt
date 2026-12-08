///|
priv struct Span {
  text : String
  style : @term.Style
  width : Int
  right : Bool
}

///|
fn cell(text : String, style : @term.Style, width : Int) -> Span {
  { text, style, width, right: false }
}

///|
fn rcell(text : String, style : @term.Style, width : Int) -> Span {
  { text, style, width, right: true }
}

///|
fn render_spans(spans : Array[Span]) -> String {
  let buf = StringBuilder()
  for s in spans {
    if s.width <= 0 {
      continue
    }
    let t = @term.ansi_truncate(s.text, s.width, "…")
    let pad = max_int(0, s.width - @term.ansi_width(t))
    if s.right {
      buf.write_string(s.style.render(repeat_str(" ", pad) + t))
    } else {
      buf.write_string(s.style.render(t + repeat_str(" ", pad)))
    }
  }
  buf.to_string()
}

///|
fn fit_line(s_in : String, w : Int, bg : @term.Color) -> String {
  if w <= 0 {
    return ""
  }
  let mut s = @term.ansi_truncate(s_in, w, "…")
  let pad = w - @term.ansi_width(s)
  if pad > 0 {
    s = s + canvas(bg).render(repeat_str(" ", pad))
  }
  s
}

///|
fn centered(
  w : Int,
  msg_in : String,
  fg : @term.Color,
  bg : @term.Color,
) -> String {
  let msg = @term.ansi_truncate(msg_in, max_int(0, w - 2), "…")
  let pad = max_int(0, w - @term.ansi_width(msg))
  let left = pad / 2
  canvas(bg).render(repeat_str(" ", left)) +
  paint(fg, bg).render(msg) +
  canvas(bg).render(repeat_str(" ", pad - left))
}

///|
fn panel(
  title : String,
  right : String,
  w : Int,
  h : Int,
  active : Bool,
  body : Array[String],
) -> Array[String] {
  let th = theme()
  let bg = th.base
  let border = if active {
    paint(th.accent, th.mantle)
  } else {
    paint(th.surface1, th.mantle)
  }
  let title_style = if active {
    paint(th.accent, th.mantle).bold(true)
  } else {
    paint(th.subtext0, th.mantle).bold(true)
  }
  let inner = w - 2

  let t = @term.ansi_truncate(title, max_int(0, inner - 4), "…")
  let tw = @term.ansi_width(t)
  let mut used = 3 + tw
  let mut r = right
  let rw = @term.ansi_width(r)
  if r != "" && used + rw + 3 > inner {
    r = ""
  }
  if r != "" {
    used += rw + 3
  }
  let fill = max_int(0, inner - used)

  let top = if r == "" {
    border.render("┌─ ") +
    title_style.render(t) +
    border.render(" " + repeat_str("─", fill) + "┐")
  } else {
    border.render("┌─ ") +
    title_style.render(t) +
    border.render(" " + repeat_str("─", fill) + " ") +
    paint(th.overlay1, th.mantle).render(r) +
    border.render(" ─┐")
  }

  let out : Array[String] = []
  out.push(top)
  let body_rows = max_int(0, h - 2)
  for i in 0..<body_rows {
    let line = if i < body.length() { body[i] } else { "" }
    out.push(
      border.render("│") + fit_line(line, inner, bg) + border.render("│"),
    )
  }
  out.push(border.render("└" + repeat_str("─", inner) + "┘"))
  out
}

///|
fn join_cols(a : Array[String], b : Array[String]) -> Array[String] {
  let n = max_int(a.length(), b.length())
  let out : Array[String] = []
  for i in 0..<n {
    let left = if i < a.length() { a[i] } else { "" }
    let right = if i < b.length() { b[i] } else { "" }
    out.push(left + right)
  }
  out
}

///|
fn blank_line(w : Int) -> String {
  canvas(theme().mantle).render(repeat_str(" ", w))
}

///|
fn kv(label : String, value : String, value_style : @term.Style, w : Int) -> String {
  let th = theme()
  let bg = th.base
  render_spans([
    cell(" ", canvas(bg), 1),
    cell(label, paint(th.overlay0, bg), 14),
    cell(" ", canvas(bg), 1),
    cell(value, value_style, max_int(0, w - 16)),
  ])
}

///|
fn smooth_bar(n : Int, total : Int, w : Int, c : @term.Color) -> String {
  let track = theme().mantle
  let mut units = n * w * 8 / max_int(1, total)
  if n > 0 && units == 0 {
    units = 1
  }
  let mut full = units / 8
  let mut rem = units % 8
  if full > w {
    full = w
    rem = 0
  }
  let blocks = [" ", "▏", "▎", "▍", "▌", "▋", "▊", "▉"]
  let buf = StringBuilder()
  buf.write_string(paint(c, track).render(repeat_str("█", full)))
  let mut used = full
  if rem > 0 && used < w {
    buf.write_string(paint(c, track).render(blocks[rem]))
    used += 1
  }
  buf.write_string(canvas(track).render(repeat_str(" ", w - used)))
  buf.to_string()
}
