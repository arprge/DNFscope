///|
fn max_int(a : Int, b : Int) -> Int {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn min_int(a : Int, b : Int) -> Int {
  if a < b {
    a
  } else {
    b
  }
}

///|
fn clamp(v : Int, lo : Int, hi : Int) -> Int {
  max_int(lo, min_int(hi, v))
}

///|
fn abs_int(v : Int) -> Int {
  if v < 0 {
    -v
  } else {
    v
  }
}

///|
fn bool_int(b : Bool) -> Int {
  if b {
    1
  } else {
    0
  }
}

///|
fn repeat_str(s : String, n : Int) -> String {
  if n <= 0 {
    return ""
  }
  let buf = StringBuilder()
  for _ in 0..<n {
    buf.write_string(s)
  }
  buf.to_string()
}

///|
pub fn human_size(b : Int64) -> String {
  let unit = 1024L
  if b < unit {
    return "\{b} B"
  }
  let mut div = unit
  let mut exp = 0
  let mut n = b / unit
  while n >= unit {
    div = div * unit
    exp += 1
    n = n / unit
  }
  let prefixes = ['K', 'M', 'G', 'T', 'P', 'E']
  let ch = if exp < prefixes.length() { prefixes[exp] } else { 'E' }
  let tenths = (b * 10L + div / 2L) / div
  let whole = tenths / 10L
  let frac = tenths % 10L
  "\{whole}.\{frac} \{ch}iB"
}

///|
pub fn fmt_date(install_time : Int64) -> String {
  @term.format_date(install_time)
}

///|
pub fn rel_date(install_time : Int64, now_secs : Int64) -> String {
  if install_time <= 0L {
    return "?"
  }
  let mut diff = now_secs - install_time
  if diff < 0L {
    diff = 0L
  }
  let days = (diff / 86400L).to_int()
  if days <= 0 {
    "today"
  } else if days == 1 {
    "1d ago"
  } else if days < 14 {
    "\{days}d ago"
  } else if days < 60 {
    "\{days / 7}w ago"
  } else if days < 365 {
    "\{days / 30}mo ago"
  } else {
    "\{days / 365}y ago"
  }
}
