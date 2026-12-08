///|
pub(all) enum Msg {
  WindowSize(Int, Int)
  Mouse(@term.MouseEvent)
  Key(@term.Key)
  SpinnerTick
  BlinkTick
  FlashTick
  CopyDone(String, String?)
  ClearNotice(String)
  DepsDone(String, Int, @dnf.DependencyResult)
  ScanDone(Array[@dnf.Package], String, Bool, Bool, Bool, String?)
  RepoDone(Array[@dnf.Package], Map[String, String], Int, String?)
}

///|
pub(all) enum Cmd {
  Quit
  SpinnerTick
  BlinkTick
  FlashTick
  NoticeTimer(String)
  Refresh(String, Bool, Bool)
  LoadRepos(Array[@dnf.Package], Int)
  LoadDeps(@dnf.Package, Int)
  SaveCache(String, Bool, Array[@dnf.Package])
  CopyName(String)
}

///|
pub async fn refresh_cmd(
  old_fp : String,
  has_data : Bool,
  include_repos : Bool,
) -> Msg {
  let fp = @dnf.fingerprint() catch {
    err => return Msg::ScanDone([], "", false, false, false, Some("\{err}"))
  }
  if has_data && fp == old_fp {
    return Msg::ScanDone([], fp, false, false, true, None)
  }
  let (pkgs, base_found, with_repos) = @dnf.build_packages(include_repos) catch {
    err => return Msg::ScanDone([], fp, false, false, false, Some("\{err}"))
  }
  @dnf.save_cache(fp, base_found, pkgs) catch {
    _ => ()
  }
  Msg::ScanDone(pkgs, fp, base_found, with_repos, false, None)
}

///|
pub async fn load_repo_sources(
  pkgs : Array[@dnf.Package],
  scan_gen : Int,
) -> Msg {
  let repos = @dnf.load_installed_repos() catch {
    err => return Msg::RepoDone(pkgs, {}, scan_gen, Some("\{err}"))
  }
  Msg::RepoDone(pkgs, repos, scan_gen, None)
}

///|
pub async fn load_dependencies_cmd(p : @dnf.Package, deps_gen : Int) -> Msg {
  let res = @dnf.load_dependencies(p)
  Msg::DepsDone(p.key(), deps_gen, res)
}

///|
fn clipboard_candidates(
  wayland : String?,
  display : String?,
) -> Array[(String, Array[String])] {
  let wl = ("wl-copy", ([] : Array[String]))
  let xclip = ("xclip", ["-selection", "clipboard"])
  let xsel = ("xsel", ["--clipboard", "--input"])
  let pb = ("pbcopy", ([] : Array[String]))
  let has_wayland = match wayland {
    Some(v) => v != ""
    None => false
  }
  let has_x11 = match display {
    Some(v) => v != ""
    None => false
  }
  if has_wayland {
    [wl, xclip, xsel, pb]
  } else if has_x11 {
    [xclip, xsel, wl, pb]
  } else {
    [wl, xclip, xsel, pb]
  }
}

///|
pub async fn copy_package_name(name : String) -> Msg {
  let candidates = clipboard_candidates(
    @env.get_env_var("WAYLAND_DISPLAY"),
    @env.get_env_var("DISPLAY"),
  )
  for cand in candidates {
    let (bin, args) = cand
    let ok = try {
      let (stdin_input, stdin_writer) = @process.write_to_process()
      let mut exit_code = 1
      @async.with_task_group((group) => {
        let _w = group.spawn(() => {
          defer stdin_writer.close()
          stdin_writer.write(@utf8.encode(name)[:])
        })
        let res = @process.run(
          bin,
          args,
          stdin=@process.ProcessInput::Shared(stdin_input),
          stdout=@process.ProcessOutput::Discard,
          stderr=@process.ProcessOutput::Discard,
        )
        exit_code = res.exit_code
      })
      exit_code == 0
    } catch {
      _ => false
    }
    if ok {
      return Msg::CopyDone(name, None)
    }
  }
  Msg::CopyDone(
    name,
    Some("no working clipboard utility found (wl-copy, xclip, xsel, pbcopy)"),
  )
}
