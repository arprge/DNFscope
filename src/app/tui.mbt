///|
fn dispatch_cmds(
  group : @async.TaskGroup,
  q : @aqueue.Queue[Msg],
  cmds : Array[Cmd],
) -> Bool {
  let mut should_quit = false
  for cmd in cmds {
    match cmd {
      Cmd::Quit => should_quit = true
      Cmd::SpinnerTick =>
        group.spawn_bg(() => {
          @async.sleep(80)
          q.put(Msg::SpinnerTick)
        })
      Cmd::BlinkTick =>
        group.spawn_bg(() => {
          @async.sleep(530)
          q.put(Msg::BlinkTick)
        })
      Cmd::FlashTick =>
        group.spawn_bg(() => {
          @async.sleep(140)
          q.put(Msg::FlashTick)
        })
      Cmd::NoticeTimer(text) =>
        group.spawn_bg(() => {
          @async.sleep(2000)
          q.put(Msg::ClearNotice(text))
        })
      Cmd::Refresh(old_fp, has_data, include_repos) =>
        group.spawn_bg(() => {
          let m = refresh_cmd(old_fp, has_data, include_repos)
          q.put(m)
        })
      Cmd::LoadRepos(pkgs, scan_gen) =>
        group.spawn_bg(() => q.put(load_repo_sources(pkgs, scan_gen)))
      Cmd::LoadDeps(p, deps_gen) =>
        group.spawn_bg(() => q.put(load_dependencies_cmd(p, deps_gen)))
      Cmd::SaveCache(fp, base_found, pkgs) =>
        group.spawn_bg(() => {
          @dnf.save_cache(fp, base_found, pkgs) catch {
            _ => ()
          }
        })
      Cmd::CopyName(name) =>
        group.spawn_bg(() => q.put(copy_package_name(name)))
    }
  }
  should_quit
}

///|
async fn render_frame(
  tty : @term.Term,
  m : Model,
  last_frame : String,
) -> String {
  let view_str = m.view()
  if view_str == last_frame {
    return last_frame
  }
  let lines = view_str.split("\n")
  let buf = StringBuilder()
  buf.write_string("\u{1b}[?2026h\u{1b}[H")
  let mut first = true
  for ln in lines {
    if !first {
      buf.write_string("\r\n")
    }
    first = false
    buf.write_string(ln.to_owned())
    buf.write_string("\u{1b}[K")
  }
  buf.write_string("\u{1b}[J\u{1b}[?2026l")
  tty.write_str(buf.to_string())
  view_str
}

///|
pub async fn run_tui(icons : Bool) -> Unit {
  let tty = @term.Term::open()
  tty.enter()
  defer @async.protect_from_cancel(() => tty.leave())

  let m = new_model(icons)
  let (w, h) = tty.size()
  m.resize(w, h)
  let mut last_frame = render_frame(tty, m, "")

  let q : @aqueue.Queue[Msg] = @aqueue.Queue(kind=@aqueue.Kind::Unbounded)

  @async.with_task_group((group) => {
    let init_cmds : Array[Cmd] = [
      Cmd::Refresh(m.fp, m.all.length() > 0, m.repo_source),
    ]
    if m.loading {
      init_cmds.push(Cmd::SpinnerTick)
    }
    ignore(dispatch_cmds(group, q, init_cmds))

    // Terminal input & resize listener
    group.spawn_bg(no_wait=true, () => {
      while true {
        let ev = tty.wait_event()
        match ev {
          @tty.Event::Resize => {
            let (nw, nh) = tty.size()
            q.put(Msg::WindowSize(nw, nh))
          }
          @tty.Event::Input =>
            match tty.read() {
              None => {
                q.put(Msg::Key(@term.Key::CtrlC))
                break
              }
              Some(bytes) =>
                for ie in @term.parse_input(bytes[:]) {
                  match ie {
                    @term.InputEvent::Key(k) => q.put(Msg::Key(k))
                    @term.InputEvent::Mouse(me) => q.put(Msg::Mouse(me))
                  }
                }
            }
        }
      }
    })

    while true {
      let msg = q.get()
      let cmds = m.update(msg)
      if dispatch_cmds(group, q, cmds) {
        break
      }
      last_frame = render_frame(tty, m, last_frame)
    }
  })
}
