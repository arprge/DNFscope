///|
test "parse_installed_repos" {
  let out = "fd-find.x86_64|9.1.0-1.fc45|updates\n" +
    "gum.x86_64|0.1.0-1.fc45|@commandline\n" +
    "systemd.x86_64|257-1.fc45|@System\n" +
    "local.x86_64|1-1|\n" +
    "code.x86_64|1.145.2-1793945328.el8|code\n"
  let repos = parse_installed_repos(out)
  assert_eq(repos.get("fd-find.x86_64|9.1.0-1.fc45"), Some("updates"))
  assert_eq(repos.get("code.x86_64|1.145.2-1793945328.el8"), Some("code"))
  assert_eq(repos.get("gum.x86_64|0.1.0-1.fc45"), None)
  assert_eq(repos.get("systemd.x86_64|257-1.fc45"), None)
  assert_eq(repos.get("local.x86_64|1-1"), None)
  assert_eq(repos.length(), 2)
}

///|
test "matches_repository" {
  let p : Package = {
    ..Package::default(),
    name: "example",
    summary: "an example package",
    repo: "copr:copr.fedorainfracloud.org:user:project",
  }
  assert_true(matches(p, "fedora"))
  let p2 : Package = { ..p, repo: "", }
  assert_false(matches(p2, "fedora"))
}

///|
test "repo_query_format_matches_rpm_evr" {
  for tag in ["%{name}.%{arch}|", "|%{version}-%{release}|", "|%{from_repo}\n"] {
    assert_true(REPO_QUERY_FORMAT.contains(tag))
  }
  assert_false(REPO_QUERY_FORMAT.contains("epoch"))
}
