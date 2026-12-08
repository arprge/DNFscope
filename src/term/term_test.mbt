///|
test "ansi width and strip" {
  let s = @term.Style::new()
    .fg(@term.Color::hex("#fabd2f"))
    .bold(true)
    .render("DNFscope")
  inspect(@term.ansi_strip(s), content="DNFscope")
  inspect(@term.ansi_width(s), content="8")
  inspect(@term.ansi_width("┌─ \u{f2d0} App 12 ─┐"), content="14")
}

///|
test "ansi truncate" {
  let plain = "hello world"
  inspect(@term.ansi_truncate(plain, 8, "…"), content="hello w…")
  inspect(@term.ansi_truncate(plain, 11, "…"), content="hello world")
  inspect(@term.ansi_truncate(plain, 1, "…"), content="…")
  inspect(@term.ansi_truncate(plain, 0, "…"), content="")

  let styled = @term.Style::new()
    .fg(@term.Color::hex("#83a598"))
    .render("hello world")
  let trunc = @term.ansi_truncate(styled, 8, "…")
  inspect(@term.ansi_width(trunc), content="8")
  inspect(@term.ansi_strip(trunc), content="hello w…")
}

///|
test "ansi wrap" {
  let lines = @term.ansi_wrap(
    "A fairly long summary that should wrap nicely", 16,
  )
  for ln in lines {
    assert_true(@term.ansi_width(ln) <= 16)
  }
  inspect(lines.length() >= 3, content="true")
}

///|
test "parse input keys and sgr mouse" {
  let evs = @term.parse_input(
    b"q\x1b[A\x1b[B\x1b[Z\x03\x1b[<0;12;5M\x1b[<0;12;5m\x1b[<64;10;10M",
  )
  inspect(evs.length(), content="8")
  assert_eq(evs[0], @term.InputEvent::Key(@term.Key::Char('q')))
  assert_eq(evs[1], @term.InputEvent::Key(@term.Key::Up))
  assert_eq(evs[2], @term.InputEvent::Key(@term.Key::Down))
  assert_eq(evs[3], @term.InputEvent::Key(@term.Key::ShiftTab))
  assert_eq(evs[4], @term.InputEvent::Key(@term.Key::CtrlC))
  assert_eq(
    evs[5],
    @term.InputEvent::Mouse({
      x: 11,
      y: 4,
      button: @term.MouseButton::Left,
      action: @term.MouseAction::Press,
    }),
  )
  assert_eq(
    evs[6],
    @term.InputEvent::Mouse({
      x: 11,
      y: 4,
      button: @term.MouseButton::Left,
      action: @term.MouseAction::Release,
    }),
  )
  assert_eq(
    evs[7],
    @term.InputEvent::Mouse({
      x: 9,
      y: 9,
      button: @term.MouseButton::WheelUp,
      action: @term.MouseAction::Press,
    }),
  )
}

///|
test "format date" {
  inspect(@term.format_date(0L), content="?")
  inspect(@term.format_date(-100L), content="?")
  inspect(@term.format_date(1709208000L), content="2024-02-29")
  inspect(@term.format_date(1577880000L), content="2020-01-01")
  let d = @term.format_date(1700000000L)
  assert_true(d.length() == 10)
}
