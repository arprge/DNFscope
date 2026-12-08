///|
#derive(Eq, Debug)
pub(all) enum Key {
  Char(Char)
  Enter
  Esc
  Tab
  ShiftTab
  Backspace
  Up
  Down
  Left
  Right
  PgUp
  PgDown
  CtrlC
  CtrlB
  CtrlD
  CtrlF
  CtrlH
  CtrlU
}

///|
#derive(Eq, Debug)
pub(all) enum MouseButton {
  Left
  WheelUp
  WheelDown
  Other
}

///|
#derive(Eq, Debug)
pub(all) enum MouseAction {
  Press
  Release
  Motion
}

///|
#derive(Eq, Debug)
pub(all) struct MouseEvent {
  x : Int
  y : Int
  button : MouseButton
  action : MouseAction
}

///|
#derive(Eq, Debug)
pub(all) enum InputEvent {
  Key(Key)
  Mouse(MouseEvent)
}

///|
fn parse_uint(bytes : BytesView, start : Int, end : Int) -> Int {
  let mut val = 0
  let mut i = start
  while i < end {
    let b = bytes[i].to_int()
    if b >= '0'.to_int() && b <= '9'.to_int() {
      val = val * 10 + (b - '0'.to_int())
    }
    i += 1
  }
  val
}

///|
/// Parses SGR mouse sequence `\x1b[<btn;x;yM` or `\x1b[<btn;x;ym`.
/// `start` points at `<`. Returns `(MouseEvent?, next_index)`.
fn parse_sgr_mouse(bytes : BytesView, start : Int) -> (MouseEvent?, Int) {
  let n = bytes.length()
  let mut i = start + 1
  let mut semi1 = -1
  let mut semi2 = -1
  let mut term = -1
  while i < n {
    let b = bytes[i].to_int()
    if b == ';'.to_int() {
      if semi1 < 0 {
        semi1 = i
      } else if semi2 < 0 {
        semi2 = i
      } else {
        return (None, i + 1)
      }
    } else if b == 'M'.to_int() || b == 'm'.to_int() {
      term = i
      break
    } else if b < '0'.to_int() || b > '9'.to_int() {
      return (None, i + 1)
    }
    i += 1
  }
  if term < 0 || semi1 < 0 || semi2 < 0 {
    return (None, n)
  }
  let btn_code = parse_uint(bytes, start + 1, semi1)
  let x = parse_uint(bytes, semi1 + 1, semi2) - 1
  let y = parse_uint(bytes, semi2 + 1, term) - 1
  let is_release = bytes[term].to_int() == 'm'.to_int()
  let is_motion = (btn_code & 32) != 0
  let button = if (btn_code & 64) != 0 {
    if (btn_code & 1) == 0 {
      MouseButton::WheelUp
    } else {
      MouseButton::WheelDown
    }
  } else if (btn_code & 3) == 0 {
    MouseButton::Left
  } else {
    MouseButton::Other
  }
  let action = if is_release {
    MouseAction::Release
  } else if is_motion {
    MouseAction::Motion
  } else {
    MouseAction::Press
  }
  (Some({ x, y, button, action }), term + 1)
}

///|
/// Decodes one UTF-8 scalar from `bytes[start..]` and returns `(Char, next_index)`.
fn decode_utf8_char(bytes : BytesView, start : Int) -> (Char, Int) {
  let n = bytes.length()
  let b0 = bytes[start].to_int()
  if b0 < 0x80 {
    return (Int::unsafe_to_char(b0), start + 1)
  }
  if (b0 & 0xE0) == 0xC0 && start + 1 < n {
    let b1 = bytes[start + 1].to_int()
    let cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
    return (Int::unsafe_to_char(cp), start + 2)
  }
  if (b0 & 0xF0) == 0xE0 && start + 2 < n {
    let b1 = bytes[start + 1].to_int()
    let b2 = bytes[start + 2].to_int()
    let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
    return (Int::unsafe_to_char(cp), start + 3)
  }
  if (b0 & 0xF8) == 0xF0 && start + 3 < n {
    let b1 = bytes[start + 1].to_int()
    let b2 = bytes[start + 2].to_int()
    let b3 = bytes[start + 3].to_int()
    let cp = ((b0 & 0x07) << 18) |
      ((b1 & 0x3F) << 12) |
      ((b2 & 0x3F) << 6) |
      (b3 & 0x3F)
    return (Int::unsafe_to_char(cp), start + 4)
  }
  ('\u{FFFD}', start + 1)
}

///|
pub fn parse_input(bytes : BytesView) -> Array[InputEvent] {
  let events : Array[InputEvent] = []
  let n = bytes.length()
  let mut i = 0
  while i < n {
    let b = bytes[i].to_int()
    if b == 0x1B {
      // Escape or CSI/SS3 sequence
      if i + 1 >= n {
        events.push(InputEvent::Key(Key::Esc))
        i += 1
        continue
      }
      let b1 = bytes[i + 1].to_int()
      if b1 == '['.to_int() {
        if i + 2 >= n {
          events.push(InputEvent::Key(Key::Esc))
          i += 2
          continue
        }
        let b2 = bytes[i + 2].to_int()
        if b2 == '<'.to_int() {
          let (ev, next) = parse_sgr_mouse(bytes, i + 2)
          if ev is Some(m) {
            events.push(InputEvent::Mouse(m))
          }
          i = next
          continue
        }
        // Standard CSI sequences
        match b2 {
          0x41 => { // 'A'
            events.push(InputEvent::Key(Key::Up))
            i += 3
          }
          0x42 => { // 'B'
            events.push(InputEvent::Key(Key::Down))
            i += 3
          }
          0x43 => { // 'C'
            events.push(InputEvent::Key(Key::Right))
            i += 3
          }
          0x44 => { // 'D'
            events.push(InputEvent::Key(Key::Left))
            i += 3
          }
          0x5A => { // 'Z'
            events.push(InputEvent::Key(Key::ShiftTab))
            i += 3
          }
          _ => {
            // Look for final byte 0x40..0x7E
            let mut j = i + 2
            while j < n {
              let c = bytes[j].to_int()
              if c >= 0x40 && c <= 0x7E {
                break
              }
              j += 1
            }
            if j < n {
              let final_b = bytes[j].to_int()
              if final_b == '~'.to_int() && j == i + 3 {
                if b2 == '5'.to_int() {
                  events.push(InputEvent::Key(Key::PgUp))
                } else if b2 == '6'.to_int() {
                  events.push(InputEvent::Key(Key::PgDown))
                }
              }
              i = j + 1
            } else {
              i = n
            }
          }
        }
        continue
      }
      if b1 == 'O'.to_int() && i + 2 < n {
        match bytes[i + 2].to_int() {
          0x41 => events.push(InputEvent::Key(Key::Up))
          0x42 => events.push(InputEvent::Key(Key::Down))
          0x43 => events.push(InputEvent::Key(Key::Right))
          0x44 => events.push(InputEvent::Key(Key::Left))
          _ => ()
        }
        i += 3
        continue
      }
      events.push(InputEvent::Key(Key::Esc))
      i += 1
      continue
    }
    match b {
      0x02 => {
        events.push(InputEvent::Key(Key::CtrlB))
        i += 1
      }
      0x03 => {
        events.push(InputEvent::Key(Key::CtrlC))
        i += 1
      }
      0x04 => {
        events.push(InputEvent::Key(Key::CtrlD))
        i += 1
      }
      0x06 => {
        events.push(InputEvent::Key(Key::CtrlF))
        i += 1
      }
      0x08 => {
        events.push(InputEvent::Key(Key::CtrlH))
        i += 1
      }
      0x09 => {
        events.push(InputEvent::Key(Key::Tab))
        i += 1
      }
      0x0A | 0x0D => {
        events.push(InputEvent::Key(Key::Enter))
        i += 1
      }
      0x15 => {
        events.push(InputEvent::Key(Key::CtrlU))
        i += 1
      }
      0x7F => {
        events.push(InputEvent::Key(Key::Backspace))
        i += 1
      }
      _ => {
        let (ch, next) = decode_utf8_char(bytes, i)
        events.push(InputEvent::Key(Key::Char(ch)))
        i = next
      }
    }
  }
  events
}
