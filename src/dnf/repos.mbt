///|
/// RepoQueryFormat yields the same name.arch|VERSION-RELEASE key that the rpm
/// scan uses, plus the repository the installed build originally came from.
/// %{version}-%{release} deliberately omits the epoch, matching rpm's EVR here.
pub const REPO_QUERY_FORMAT : String = "%{name}.%{arch}|%{version}-%{release}|%{from_repo}\n"

///|
/// LoadInstalledRepos maps name.arch|EVR to the repository that installed that
/// build.
pub async fn load_installed_repos() -> Map[String, String] {
  let out = run_cmd("dnf5", [
    "repoquery",
    "--installed",
    "--queryformat",
    REPO_QUERY_FORMAT,
  ])
  parse_installed_repos(out)
}

///|
fn parse_installed_repos(out : String) -> Map[String, String] {
  let repos : Map[String, String] = Map([])
  for raw_line in out.split("\n") {
    let line = raw_line.trim_end(chars="\r").to_owned()
    match line.rev_find("|") {
      None => continue
      Some(sep) if sep <= 0 => continue
      Some(sep) => {
        let repo = line[sep + 1:].to_owned()
        if repo == "" || repo.has_prefix("@") {
          continue
        }
        repos[line[:sep].to_owned()] = repo
      }
    }
  }
  repos
}
