///|
extern "C" fn c_get_winsize() -> Int64 = "dnf_tui_get_winsize"

///|
extern "C" fn c_now_unix_secs() -> Int64 = "dnf_tui_now_unix_secs"

///|
extern "C" fn c_format_date(secs : Int64) -> Bytes = "dnf_tui_format_date"

///|
pub fn now_unix_secs() -> Int64 {
  c_now_unix_secs()
}

///|
pub fn format_date(secs : Int64) -> String {
  if secs <= 0L {
    return "?"
  }
  @utf8.decode_lossy(c_format_date(secs)[:])
}

///|
pub fn get_winsize() -> (Int, Int)? {
  let packed = c_get_winsize()
  if packed < 0L {
    return None
  }
  let cols = (packed >> 32).to_int()
  let rows = (packed & 0xFFFFL).to_int()
  Some((cols, rows))
}

///|
pub struct Term {
  tty : @tty.Tty
}

///|
pub async fn Term::open() -> Term {
  let tty = @tty.open()
  { tty, }
}

///|
pub async fn Term::enter(self : Term) -> Unit {
  self.tty.enter_raw_mode()
  self.write_str("\u{1b}[?1049h\u{1b}[?1002h\u{1b}[?1006h\u{1b}[?25l\u{1b}[2J\u{1b}[H")
}

///|
pub async fn Term::leave(self : Term) -> Unit {
  self.write_str("\u{1b}[?25h\u{1b}[?1006l\u{1b}[?1002l\u{1b}[?1049l") catch {
    _ => ()
  }
  self.tty.leave_raw_mode() catch {
    _ => ()
  }
}

///|
pub fn Term::size(self : Term) -> (Int, Int) {
  match get_winsize() {
    Some((w, h)) => (w, h)
    None => {
      let (w, h) = self.tty.size() catch { _ => (80, 24) }
      (w, h)
    }
  }
}

///|
pub async fn Term::wait_event(self : Term) -> @tty.Event {
  self.tty.wait_resize()
}

///|
pub async fn Term::read(self : Term) -> Bytes? {
  self.tty.read()
}

///|
pub async fn Term::write_str(self : Term, s : String) -> Unit {
  self.tty.write(@utf8.encode(s)[:])
}
