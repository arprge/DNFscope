///|
#derive(Eq, @debug.Debug)
pub suberror DnfError {
  DnfError(String)
}

///|
async fn run_cmd(program : String, args : Array[String]) -> String {
  let env : Map[String, String] = { "LC_ALL": "C", "LANG": "C" }
  let res = @process.run(
    program,
    args,
    extra_env=env,
    inherit_env=true,
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=fn(_) { true },
  )
  if res.exit_code != 0 {
    let err_msg = res.stderr_text().trim(chars=" \t\r\n").to_owned()
    if err_msg != "" {
      raise DnfError("\{program}: exit \{res.exit_code}: \{err_msg}")
    }
    raise DnfError("\{program}: exit \{res.exit_code}")
  }
  res.stdout_text()
}
