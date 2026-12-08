///|
fn make_test_pkg(
  name : String,
  size : Int64,
  install_time : Int64,
  has_desktop : Bool,
  commands : Array[String],
  from_base? : Bool = false,
  dev_noise? : Bool = false,
  system_component? : Bool = false,
) -> @dnf.Package {
  let base = @dnf.Package::default()
  {
    ..base,
    name,
    arch: "x86_64",
    evr: "1.0.0-1.fc45",
    summary: "Summary for " + name,
    size,
    install_time,
    reason: "User",
    has_desktop,
    commands,
    from_base,
    dev_noise,
    system_component,
  }
}

///|
fn setup_update_model() -> Model {
  let m = base_model(true)
  m.loading = false
  m.all = [
    make_test_pkg("app-a", 3000L, 100L, true, []),
    make_test_pkg("cli-b", 1000L, 300L, false, ["beta"]),
    make_test_pkg("lib-c", 2000L, 200L, false, []),
    make_test_pkg("base-tool", 500L, 50L, false, ["base"], from_base=true),
    make_test_pkg("dev-pkg", 400L, 40L, false, ["dev"], dev_noise=true),
  ]
  m.resize(100, 24)
  m.rebuild_rows()
  m
}

///|
test "update key navigation and quit" {
  let m = setup_update_model()
  assert_eq(m.visible.length(), 2)
  assert_eq(m.cursor, 0)

  ignore(m.update(Msg::Key(@term.Key::Char('j'))))
  assert_eq(m.cursor, 1)
  ignore(m.update(Msg::Key(@term.Key::Down)))
  assert_eq(m.cursor, 1)
  ignore(m.update(Msg::Key(@term.Key::Char('k'))))
  assert_eq(m.cursor, 0)
  ignore(m.update(Msg::Key(@term.Key::Char('G'))))
  assert_eq(m.cursor, 1)
  ignore(m.update(Msg::Key(@term.Key::Char('g'))))
  assert_eq(m.cursor, 0)

  let q_cmds = m.update(Msg::Key(@term.Key::Char('q')))
  assert_eq(q_cmds.length(), 1)
  assert_true(q_cmds[0] is Cmd::Quit)
}

///|
test "update search mode" {
  let m = setup_update_model()
  let cmds = m.update(Msg::Key(@term.Key::Char('/')))
  assert_true(m.searching)
  assert_true(m.caret_on)
  assert_eq(cmds.length(), 1)
  assert_true(cmds[0] is Cmd::BlinkTick)

  ignore(m.update(Msg::Key(@term.Key::Char('c'))))
  ignore(m.update(Msg::Key(@term.Key::Char('l'))))
  assert_eq(m.query, "cl")
  assert_eq(m.visible.length(), 1)
  assert_eq(m.visible[0].name, "cli-b")

  ignore(m.update(Msg::Key(@term.Key::Backspace)))
  assert_eq(m.query, "c")
  ignore(m.update(Msg::Key(@term.Key::CtrlU)))
  assert_eq(m.query, "")
  assert_eq(m.visible.length(), 2)

  ignore(m.update(Msg::Key(@term.Key::Char('a'))))
  ignore(m.update(Msg::Key(@term.Key::Enter)))
  assert_true(!m.searching)
  assert_true(!m.caret_on)
  assert_eq(m.query, "a")

  ignore(m.update(Msg::Key(@term.Key::Char('/'))))
  ignore(m.update(Msg::Key(@term.Key::Char('x'))))
  ignore(m.update(Msg::Key(@term.Key::Esc)))
  assert_true(!m.searching)
  assert_eq(m.query, "")
  assert_eq(m.visible.length(), 2)
}

///|
test "update sort and filter cycling" {
  let m = setup_update_model()
  assert_eq(m.sort_mode, @dnf.SortMode::SortDate)
  assert_true(m.sort_desc)

  ignore(m.update(Msg::Key(@term.Key::Char('s'))))
  assert_eq(m.sort_mode, @dnf.SortMode::SortName)
  assert_true(!m.sort_desc)
  assert_eq(m.visible[0].name, "app-a")

  ignore(m.update(Msg::Key(@term.Key::Char('S'))))
  assert_true(m.sort_desc)
  assert_eq(m.visible[0].name, "cli-b")

  ignore(m.update(Msg::Key(@term.Key::Tab)))
  assert_eq(m.kind, @dnf.KindFilter::KindApp)
  assert_eq(m.visible.length(), 1)
  assert_eq(m.visible[0].name, "app-a")

  ignore(m.update(Msg::Key(@term.Key::ShiftTab)))
  assert_eq(m.kind, @dnf.KindFilter::KindAll)

  ignore(m.update(Msg::Key(@term.Key::Char('3'))))
  assert_eq(m.kind, @dnf.KindFilter::KindCLI)
  assert_eq(m.visible.length(), 1)
  assert_eq(m.visible[0].name, "cli-b")

  ignore(m.update(Msg::Key(@term.Key::Char('1'))))
  ignore(m.update(Msg::Key(@term.Key::Char('a'))))
  assert_true(m.filters.all_user)
  assert_eq(m.visible.length(), 3)

  ignore(m.update(Msg::Key(@term.Key::Char('b'))))
  assert_true(m.filters.include_base)
  assert_eq(m.visible.length(), 4)

  ignore(m.update(Msg::Key(@term.Key::Char('d'))))
  assert_true(m.filters.show_dev)
  assert_eq(m.visible.length(), 5)
}

///|
test "update ScanDone clears deps and increments generations" {
  let m = setup_update_model()
  m.repo_source = true
  let old_scan_gen = m.scan_gen
  let old_deps_gen = m.deps_gen
  m.deps.set("alpha-app.x86_64|1.0.0-1.fc45", {
    requires: ["glibc"],
    required_by: [],
    err: None,
  })
  m.deps_loading = "alpha-app.x86_64|1.0.0-1.fc45"

  let new_pkgs = [make_test_pkg("delta-cli", 1200L, 400L, false, ["delta"])]
  let cmds = m.update(Msg::ScanDone(new_pkgs, "fp-2", true, false, false, None))
  assert_eq(m.scan_gen, old_scan_gen + 1)
  assert_eq(m.deps_gen, old_deps_gen + 1)
  assert_eq(m.deps_loading, "")
  assert_eq(m.deps.length(), 0)
  assert_eq(m.fp, "fp-2")
  assert_true(m.base_found)
  assert_true(m.repo_loading)
  assert_true(cmds.length() == 2)
}

///|
test "update RepoDone stale guard and rebuild_rows" {
  let m = setup_update_model()
  m.repo_source = true
  m.fp = "fp-cur"
  m.scan_gen = 2
  m.repo_loading = true

  let stale_repos : Map[String, String] = {
    "cli-b.x86_64|1.0.0-1.fc45": "stale-repo",
  }
  let stale_cmds = m.update(Msg::RepoDone(m.all, stale_repos, 1, None))
  assert_eq(stale_cmds.length(), 0)
  assert_true(m.repo_loading)
  assert_eq(m.visible[0].repo, "")

  let fresh_repos : Map[String, String] = {
    "cli-b.x86_64|1.0.0-1.fc45": "fedora",
  }
  let fresh_cmds = m.update(Msg::RepoDone(m.all, fresh_repos, 2, None))
  assert_true(!m.repo_loading)
  assert_true(m.repo_loaded)
  assert_eq(m.visible[0].repo, "fedora")
  assert_eq(fresh_cmds.length(), 1)
  assert_true(fresh_cmds[0] is Cmd::SaveCache(_, _, _))
}

///|
test "update DepsDone stale guard" {
  let m = setup_update_model()
  let cmds = m.update(Msg::Key(@term.Key::Char('r')))
  assert_eq(cmds.length(), 1)
  guard m.selected() is Some(sel) else { fail("expected selected package") }
  let key = sel.key()
  let cur_gen = m.deps_gen
  assert_eq(m.deps_loading, key)

  let stale_res : @dnf.DependencyResult = {
    requires: ["old"],
    required_by: [],
    err: None,
  }
  ignore(m.update(Msg::DepsDone(key, cur_gen - 1, stale_res)))
  assert_true(!m.deps.contains(key))
  assert_eq(m.deps_loading, key)

  ignore(m.update(Msg::DepsDone("other.pkg", cur_gen, stale_res)))
  assert_true(!m.deps.contains("other.pkg"))
  assert_eq(m.deps_loading, key)

  let ok_res : @dnf.DependencyResult = {
    requires: ["glibc"],
    required_by: [],
    err: None,
  }
  ignore(m.update(Msg::DepsDone(key, cur_gen, ok_res)))
  assert_eq(m.deps_loading, "")
  assert_true(m.deps.contains(key))
}

///|
test "update ClearNotice only clears matching notice" {
  let m = setup_update_model()
  ignore(m.update(Msg::CopyDone("alpha", None)))
  assert_eq(m.notice, "copied alpha")

  ignore(m.update(Msg::ClearNotice("copied other")))
  assert_eq(m.notice, "copied alpha")

  ignore(m.update(Msg::ClearNotice("copied alpha")))
  assert_eq(m.notice, "")
}

///|
test "clipboard candidates order by display env" {
  let wl = clipboard_candidates(Some("wayland-0"), Some(":0"))
  assert_eq(wl[0].0, "wl-copy")

  let x11 = clipboard_candidates(None, Some(":0"))
  assert_eq(x11[0].0, "xclip")
  assert_eq(x11[1].0, "xsel")
  assert_eq(x11[2].0, "wl-copy")

  let empty_wl = clipboard_candidates(Some(""), Some(":1"))
  assert_eq(empty_wl[0].0, "xclip")
}
