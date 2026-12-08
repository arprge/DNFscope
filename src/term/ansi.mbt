///|
#derive(Eq, Debug)
pub(all) struct Color {
  r : Int
  g : Int
  b : Int
}

///|
fn hex_nibble(c : Char) -> Int {
  let code = c.to_int()
  if code >= '0'.to_int() && code <= '9'.to_int() {
    code - '0'.to_int()
  } else if code >= 'a'.to_int() && code <= 'f'.to_int() {
    10 + code - 'a'.to_int()
  } else if code >= 'A'.to_int() && code <= 'F'.to_int() {
    10 + code - 'A'.to_int()
  } else {
    0
  }
}

///|
pub fn Color::hex(s : String) -> Color {
  let chars : Array[Char] = []
  for c in s {
    if c != '#' {
      chars.push(c)
    }
  }
  if chars.length() < 6 {
    return { r: 0, g: 0, b: 0 }
  }
  let r = hex_nibble(chars[0]) * 16 + hex_nibble(chars[1])
  let g = hex_nibble(chars[2]) * 16 + hex_nibble(chars[3])
  let b = hex_nibble(chars[4]) * 16 + hex_nibble(chars[5])
  { r, g, b }
}

///|
#derive(Eq, Debug)
pub(all) struct Style {
  fg_color : Color?
  bg_color : Color?
  is_bold : Bool
}

///|
pub fn Style::new() -> Style {
  { fg_color: None, bg_color: None, is_bold: false }
}

///|
pub fn Style::fg(self : Style, c : Color) -> Style {
  { ..self, fg_color: Some(c) }
}

///|
pub fn Style::bg(self : Style, c : Color) -> Style {
  { ..self, bg_color: Some(c) }
}

///|
pub fn Style::bold(self : Style, b : Bool) -> Style {
  { ..self, is_bold: b }
}

///|
pub fn Style::render(self : Style, text : String) -> String {
  if text == "" {
    return ""
  }
  if self.fg_color is None && self.bg_color is None && !self.is_bold {
    return text
  }
  let buf = StringBuilder()
  buf.write_string("\u{1b}[")
  let mut first = true
  if self.is_bold {
    buf.write_char('1')
    first = false
  }
  if self.fg_color is Some(c) {
    if !first {
      buf.write_char(';')
    }
    buf.write_string("38;2;")
    buf.write_string(c.r.to_string())
    buf.write_char(';')
    buf.write_string(c.g.to_string())
    buf.write_char(';')
    buf.write_string(c.b.to_string())
    first = false
  }
  if self.bg_color is Some(c) {
    if !first {
      buf.write_char(';')
    }
    buf.write_string("48;2;")
    buf.write_string(c.r.to_string())
    buf.write_char(';')
    buf.write_string(c.g.to_string())
    buf.write_char(';')
    buf.write_string(c.b.to_string())
  }
  buf.write_char('m')
  buf.write_string(text)
  buf.write_string("\u{1b}[0m")
  buf.to_string()
}

///|
fn char_width(c : Char) -> Int {
  let cp = c.to_int()
  if cp < 0x20 || (cp >= 0x7F && cp <= 0x9F) {
    return 0
  }
  if (cp >= 0x0300 && cp <= 0x036F) ||
    (cp >= 0x200B && cp <= 0x200F) ||
    (cp >= 0xFE00 && cp <= 0xFE0F) {
    return 0
  }
  if (cp >= 0x1100 && cp <= 0x115F) ||
    cp == 0x2329 ||
    cp == 0x232A ||
    (cp >= 0x2E80 && cp <= 0x303E) ||
    (cp >= 0x3040 && cp <= 0xA4CF) ||
    (cp >= 0xAC00 && cp <= 0xD7A3) ||
    (cp >= 0xF900 && cp <= 0xFAFF) ||
    (cp >= 0xFE10 && cp <= 0xFE19) ||
    (cp >= 0xFE30 && cp <= 0xFE6F) ||
    (cp >= 0xFF00 && cp <= 0xFF60) ||
    (cp >= 0xFFE0 && cp <= 0xFFE6) ||
    (cp >= 0x1F300 && cp <= 0x1FAFF) ||
    (cp >= 0x20000 && cp <= 0x2FFFD) ||
    (cp >= 0x30000 && cp <= 0x3FFFD) {
    return 2
  }
  1
}

///|
/// Advances `i` past an ANSI escape sequence starting at `chars[i] == '\u{1b}'`.
/// Returns the index after the escape sequence.
fn skip_ansi(chars : Array[Char], start : Int) -> Int {
  let n = chars.length()
  let mut i = start + 1
  if i >= n {
    return i
  }
  let next = chars[i]
  if next == '[' {
    i += 1
    while i < n {
      let code = chars[i].to_int()
      i += 1
      if code >= 0x40 && code <= 0x7E {
        break
      }
    }
    return i
  }
  if next == ']' {
    i += 1
    while i < n {
      if chars[i] == '\u{07}' {
        i += 1
        break
      }
      if chars[i] == '\u{1b}' && i + 1 < n && chars[i + 1] == '\\' {
        i += 2
        break
      }
      i += 1
    }
    return i
  }
  i + 1
}

///|
pub fn ansi_strip(s : String) -> String {
  let chars = s.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    if chars[i] == '\u{1b}' {
      i = skip_ansi(chars, i)
    } else {
      buf.write_char(chars[i])
      i += 1
    }
  }
  buf.to_string()
}

///|
pub fn ansi_width(s : String) -> Int {
  let chars = s.to_array()
  let n = chars.length()
  let mut w = 0
  let mut i = 0
  while i < n {
    if chars[i] == '\u{1b}' {
      i = skip_ansi(chars, i)
    } else {
      w += char_width(chars[i])
      i += 1
    }
  }
  w
}

///|
pub fn ansi_truncate(s : String, max_w : Int, tail : String) -> String {
  if max_w <= 0 {
    return ""
  }
  if ansi_width(s) <= max_w {
    return s
  }
  let tail_w = ansi_width(tail)
  let limit = if max_w > tail_w { max_w - tail_w } else { 0 }
  let chars = s.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut w = 0
  let mut i = 0
  let mut has_ansi = false
  while i < n {
    if chars[i] == '\u{1b}' {
      has_ansi = true
      let next = skip_ansi(chars, i)
      while i < next {
        buf.write_char(chars[i])
        i += 1
      }
      continue
    }
    let cw = char_width(chars[i])
    if w + cw > limit {
      break
    }
    buf.write_char(chars[i])
    w += cw
    i += 1
  }
  if max_w > tail_w {
    buf.write_string(tail)
  } else {
    // Fit as much of tail as possible within max_w
    let mut tw = 0
    for c in tail {
      let cw = char_width(c)
      if tw + cw > max_w {
        break
      }
      buf.write_char(c)
      tw += cw
    }
  }
  if has_ansi {
    buf.write_string("\u{1b}[0m")
  }
  buf.to_string()
}

///|
pub fn ansi_wrap(s : String, width : Int) -> Array[String] {
  if width <= 0 {
    return [s]
  }
  let lines : Array[String] = []
  for raw_line in s.split("\n") {
    let line = raw_line.to_owned()
    if line == "" {
      lines.push("")
      continue
    }
    let cur = StringBuilder()
    let mut cur_w = 0
    let word = StringBuilder()
    let mut word_w = 0
    let chars = line.to_array()
    let n = chars.length()
    let mut i = 0
    while i <= n {
      let is_end = i == n
      let is_space = if !is_end { chars[i] == ' ' } else { false }
      if is_end || is_space {
        if word_w > 0 {
          if cur_w == 0 {
            if word_w <= width {
              cur.write_string(word.to_string())
              cur_w = word_w
            } else {
              // Hard break long word
              for c in word.to_string() {
                let cw = char_width(c)
                if cur_w + cw > width && cur_w > 0 {
                  lines.push(cur.to_string())
                  cur.reset()
                  cur_w = 0
                }
                cur.write_char(c)
                cur_w += cw
              }
            }
          } else if cur_w + 1 + word_w <= width {
            cur.write_char(' ')
            cur.write_string(word.to_string())
            cur_w += 1 + word_w
          } else {
            lines.push(cur.to_string())
            cur.reset()
            cur_w = 0
            if word_w <= width {
              cur.write_string(word.to_string())
              cur_w = word_w
            } else {
              for c in word.to_string() {
                let cw = char_width(c)
                if cur_w + cw > width && cur_w > 0 {
                  lines.push(cur.to_string())
                  cur.reset()
                  cur_w = 0
                }
                cur.write_char(c)
                cur_w += cw
              }
            }
          }
          word.reset()
          word_w = 0
        }
        i += 1
      } else {
        let c = chars[i]
        word.write_char(c)
        word_w += char_width(c)
        i += 1
      }
    }
    if cur_w > 0 {
      lines.push(cur.to_string())
    } else if lines.is_empty() {
      lines.push("")
    }
  }
  lines
}
