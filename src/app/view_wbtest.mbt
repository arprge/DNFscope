///|
fn test_packages() -> Array[@dnf.Package] {
  let base = @term.now_unix_secs() - 153L * 86400L
  let names = [
    "code", "fzf", "eza", "fd-find", "lazygit", "starship", "kitty", "mpv",
    "zen-browser", "yazi", "zsh", "zoxide", "gum", "matugen", "ffmpeg",
    "steam", "wtype", "7zip-standalone", "aajohan-comfortaa-fonts", "dms",
  ]
  let pkgs : Array[@dnf.Package] = []
  for i in 0..<names.length() {
    let n = names[i]
    let p = @dnf.Package::default()
    let has_desktop = i % 3 == 0
    let commands = if i % 3 == 1 {
      [n, n + "-helper", n + "-ctl"]
    } else {
      []
    }
    let pkg : @dnf.Package = {
      ..p,
      name: n,
      arch: "x86_64",
      evr: "1.0.0-1.fc45",
      summary: "A fairly long summary that should be truncated instead of wrapping in narrow terminals.",
      url: "https://example.test/" + n,
      size: (i + 1).to_int64() * 1024L * 1024L,
      install_time: base + i.to_int64() * 86400L,
      reason: "User",
      has_desktop,
      commands,
    }
    pkgs.push(pkg)
  }
  pkgs
}

///|
fn view_at(
  icons : Bool,
  w : Int,
  h : Int,
  mutate : (Model) -> Unit,
) -> Array[String] {
  let m = base_model(icons)
  m.loading = false
  m.all = test_packages()
  m.resize(w, h)
  m.rebuild_rows()
  mutate(m)
  m.resize(w, h)
  let out : Array[String] = []
  for ln in m.view().split("\n") {
    out.push(ln.to_owned())
  }
  out
}

///|
test "view fits terminal" {
  let sizes = [
    (120, 30),
    (100, 28),
    (80, 24),
    (64, 20),
    (50, 14),
    (40, 12),
    (30, 8),
  ]
  for icons in [true, false] {
    for sz in sizes {
      let (w, h) = sz
      let lines = view_at(icons, w, h, fn(_) { () })
      assert_eq(lines.length(), h)
      for ln in lines {
        assert_eq(@term.ansi_width(ln), w)
      }
    }
  }
}

///|
test "view fits terminal states" {
  let sizes = [(120, 30), (80, 24), (50, 14), (30, 8)]
  let states : Array[(String, (Model) -> Unit)] = [
    ("help", fn(m) { m.help = true }),
    (
      "search",
      fn(m) {
        m.searching = true
        m.query = "zzz"
        m.rebuild_rows()
      },
    ),
    (
      "empty",
      fn(m) {
        m.query = "no-such-package"
        m.rebuild_rows()
      },
    ),
    ("loading", fn(m) { m.loading = true }),
    ("flash", fn(m) { m.flash = true }),
    ("error", fn(m) { m.err = Some("boom") }),
    (
      "requirements",
      fn(m) {
        m.deps_mode = @dnf.DependencyMode::DepRequires
        if m.selected() is Some(p) {
          m.deps.set(p.key(), {
            requires: ["glibc >= 2.38", "libxkbcommon.so.0()(64bit)"],
            required_by: ["other-1.0-1.fc45.x86_64"],
            err: None,
          })
        }
      },
    ),
  ]
  for st in states {
    let (_name, mutate) = st
    for sz in sizes {
      let (w, h) = sz
      let lines = view_at(true, w, h, mutate)
      assert_eq(lines.length(), h)
      for ln in lines {
        assert_eq(@term.ansi_width(ln), w)
      }
    }
  }
}

///|
test "detail panel shows install repository" {
  let cases = [
    ("", false, true, false, "unknown"),
    ("fedora", false, true, false, "fedora"),
    ("", true, false, false, "loading…"),
    ("", false, false, false, "loading…"),
    ("", false, false, true, "lookup failed"),
  ]
  for c in cases {
    let (repo, loading, loaded, failed, want) = c
    let m = base_model(false)
    m.loading = false
    m.repo_source = true
    m.repo_loading = loading
    m.repo_loaded = loaded
    m.repo_failed = failed
    let base_pkg = @dnf.Package::default()
    m.all = [
      {
        ..base_pkg,
        name: "example",
        arch: "x86_64",
        evr: "1.0",
        repo,
        commands: ["example"],
      },
    ]
    m.rebuild_rows()

    let plain = @term.ansi_strip(m.detail_panel(80, 20, false).join("\n"))
    assert_true(plain.contains("installed from"))
    assert_true(plain.contains(want))
    if want != "unknown" {
      assert_false(plain.contains("unknown"))
    }
  }
}

///|
test "detail panel shows dependency sections" {
  for mode in [
    @dnf.DependencyMode::DepRequires,
    @dnf.DependencyMode::DepRequiredBy,
  ] {
    let m = base_model(false)
    m.loading = false
    m.deps_mode = mode
    let base_pkg = @dnf.Package::default()
    m.all = [
      {
        ..base_pkg,
        name: "example",
        arch: "x86_64",
        evr: "1.0",
        commands: ["example"],
      },
    ]
    m.rebuild_rows()
    m.deps.set("example.x86_64", {
      requires: ["glibc >= 2.38"],
      required_by: ["other-1.0-1.fc45.x86_64"],
      err: None,
    })

    let plain = @term.ansi_strip(m.detail_panel(80, 20, false).join("\n"))
    if mode == @dnf.DependencyMode::DepRequires {
      assert_true(plain.contains("Details"))
      assert_true(plain.contains("requires"))
      assert_true(plain.contains("glibc >= 2.38"))
      assert_false(plain.contains("required by"))
      assert_false(plain.contains("other-1.0-1.fc45.x86_64"))
    } else {
      assert_true(plain.contains("Details"))
      assert_true(plain.contains("required by"))
      assert_true(plain.contains("other-1.0-1.fc45.x86_64"))
      assert_false(plain.contains("requires"))
      assert_false(plain.contains("glibc >= 2.38"))
    }
  }
}

///|
test "shift+r swaps dependency sections" {
  let m = base_model(false)
  m.loading = false
  let base_pkg = @dnf.Package::default()
  m.all = [
    {
      ..base_pkg,
      name: "example",
      arch: "x86_64",
      evr: "1.0",
      commands: ["example"],
    },
  ]
  m.rebuild_rows()

  ignore(m.handle_key(@term.Key::Char('R')))
  assert_eq(m.deps_mode, @dnf.DependencyMode::DepRequiredBy)

  ignore(m.handle_key(@term.Key::Char('r')))
  assert_eq(m.deps_mode, @dnf.DependencyMode::DepRequires)

  ignore(m.handle_key(@term.Key::Char('R')))
  assert_eq(m.deps_mode, @dnf.DependencyMode::DepRequiredBy)

  ignore(m.handle_key(@term.Key::Char('R')))
  assert_eq(m.deps_mode, @dnf.DependencyMode::DepNone)
}

///|
test "repo origin loads after pending scan" {
  let m = base_model(false)
  m.loading = true

  ignore(m.handle_key(@term.Key::Char('o')))
  assert_true(m.repo_source && m.repo_loading && !m.repo_loaded)

  let base_pkg = @dnf.Package::default()
  let pkgs = [
    {
      ..base_pkg,
      name: "fd-find",
      arch: "x86_64",
      evr: "9.1.0-1.fc45",
      commands: ["fd"],
    },
  ]
  let cmds = m.update(Msg::ScanDone(pkgs, "fp", false, false, false, None))
  assert_true(cmds.length() >= 2)
  assert_true(m.repo_loading && !m.repo_loaded)

  let repos : Map[String, String] = Map([])
  repos.set("fd-find.x86_64|9.1.0-1.fc45", "updates")
  ignore(m.update(Msg::RepoDone(m.all, repos, m.scan_gen, None)))
  assert_true(m.repo_loaded && !m.repo_loading && !m.repo_failed)
  assert_eq(m.all[0].repo, "updates")
}

///|
test "scroll window" {
  let m = base_model(true)
  m.loading = false
  m.all = test_packages()
  m.resize(100, 16)
  m.rebuild_rows()

  m.jump(m.visible.length() - 1)
  assert_true(m.offset + m.lay.body_h > m.cursor)
  assert_eq(m.offset, m.visible.length() - m.lay.body_h)

  m.jump(0)
  assert_eq(m.offset, 0)
}

///|
test "mouse focus and resize" {
  let m = base_model(false)
  m.loading = false
  m.all = test_packages()
  m.rebuild_rows()

  assert_eq(m.lay.mode, LayoutMode::ModeSplit)
  let old_detail_w = m.lay.det_w
  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w + 2,
        y: m.content_start_y(),
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Press,
      }),
    ),
  )
  assert_eq(m.focused, Pane::PaneDetails)

  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w,
        y: m.content_start_y(),
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Press,
      }),
    ),
  )
  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w - 8,
        y: m.content_start_y(),
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Motion,
      }),
    ),
  )
  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w - 8,
        y: m.content_start_y(),
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Release,
      }),
    ),
  )
  assert_eq(m.lay.det_w, old_detail_w + 8)

  let old_detail_h = m.lay.det_h
  let old_overview_h = m.lay.ov_h
  let boundary_y = m.content_start_y() + m.lay.det_h
  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w + 2,
        y: boundary_y,
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Press,
      }),
    ),
  )
  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w + 2,
        y: boundary_y + 3,
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Motion,
      }),
    ),
  )
  ignore(
    m.update(
      Msg::Mouse({
        x: m.lay.list_w + 2,
        y: boundary_y + 3,
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Release,
      }),
    ),
  )
  assert_eq(m.lay.det_h, old_detail_h + 3)
  assert_eq(m.lay.ov_h, old_overview_h - 3)

  m.resize(60, 20)
  assert_eq(m.lay.mode, LayoutMode::ModeStack)
  let old_stack_detail_h = m.lay.det_h
  let stack_boundary_y = m.content_start_y() + m.lay.list_h
  ignore(
    m.update(
      Msg::Mouse({
        x: 10,
        y: stack_boundary_y,
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Press,
      }),
    ),
  )
  ignore(
    m.update(
      Msg::Mouse({
        x: 10,
        y: stack_boundary_y - 2,
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Motion,
      }),
    ),
  )
  ignore(
    m.update(
      Msg::Mouse({
        x: 10,
        y: stack_boundary_y - 2,
        button: @term.MouseButton::Left,
        action: @term.MouseAction::Release,
      }),
    ),
  )
  assert_eq(m.lay.det_h, old_stack_detail_h + 2)
}

///|
test "rel date" {
  let now = 1793880000L
  let cases = [
    (0, "today"),
    (1, "1d ago"),
    (4, "4d ago"),
    (9, "9d ago"),
    (20, "2w ago"),
    (40, "5w ago"),
    (200, "6mo ago"),
    (400, "1y ago"),
  ]
  for c in cases {
    let (days, want) = c
    let got = rel_date(now - days.to_int64() * 86400L, now)
    assert_eq(got, want)
  }
}

///|
test "dependency scroll" {
  let m = base_model(false)
  m.loading = false
  let base_pkg = @dnf.Package::default()
  m.all = [{ ..base_pkg, name: "example", arch: "x86_64", commands: ["example"] }]
  m.rebuild_rows()
  m.deps_mode = @dnf.DependencyMode::DepRequires
  m.lay = { ..m.lay, det_h: 4 }
  m.deps.set("example.x86_64", {
    requires: ["one", "two", "three", "four"],
    required_by: [],
    err: None,
  })

  m.move_dependencies(1)
  assert_eq(m.deps_offset, 1)
  m.jump_dependencies(true)
  assert_eq(m.deps_offset, 3)
}

///|
test "kind tabs" {
  let m = base_model(true)
  m.loading = false
  m.all = test_packages()
  m.rebuild_rows()
  let all = m.visible.length()
  assert_eq(m.counts[0], all)
  assert_eq(m.counts[1] + m.counts[2] + m.counts[3], all)

  m.kind = @dnf.KindFilter::KindApp
  m.rebuild_rows()
  assert_eq(m.visible.length(), m.counts[1])
  assert_eq(m.counts[0], all)
  for p in m.visible {
    assert_eq(p.kind_label(), "app")
  }
  assert_eq(@dnf.KindFilter::KindPkg.next(1), @dnf.KindFilter::KindAll)
  assert_eq(@dnf.KindFilter::KindAll.next(-1), @dnf.KindFilter::KindPkg)
}
