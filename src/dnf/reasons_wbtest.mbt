///|
test "is_user_reason_checks" {
  assert_true(is_user_reason("User"))
  assert_true(is_user_reason("External User"))
  assert_false(is_user_reason("Dependency"))
  assert_false(is_user_reason("Weak Dependency"))
  assert_false(is_user_reason(""))
}

///|
test "parse_reason_line_variants" {
  assert_eq(
    parse_reason_line("\"fd-find.x86_64\" = {reason = \"User\"}"),
    Some(("fd-find.x86_64", "User")),
  )
  assert_eq(
    parse_reason_line(
      "\"vim.x86_64\"={ reason = \"External User\" , } # trailing comment",
    ),
    Some(("vim.x86_64", "External User")),
  )
  assert_eq(parse_reason_line("fd-find.x86_64 = {reason = \"User\"}"), None)
  assert_eq(parse_reason_line("\"\" = {reason = \"User\"}"), None)
  assert_eq(parse_reason_line("\"a\\b\" = {reason = \"User\"}"), None)
  assert_eq(parse_reason_line("\"a.x86_64\" = {reason = \"\"}"), None)
  assert_eq(parse_reason_line("\"a.x86_64\" = {other = \"User\"}"), None)
  assert_eq(parse_reason_line("\"a.x86_64\" = {reason = \"User\" extra}"), None)
}

///|
test "parse_reasons_sections_comments_and_errors" {
  let toml = "# header\n[system]\nversion = \"1\"\n\n[packages] # section comment\n\"bash.x86_64\" = {reason = \"External User\"}\n\"glibc.x86_64\" = { reason = \"Dependency\", }\n[other]\nignored = 1\n"
  let reasons = parse_reasons(toml)
  assert_eq(reasons.get("bash.x86_64"), Some("External User"))
  assert_eq(reasons.get("glibc.x86_64"), Some("Dependency"))
  assert_eq(reasons.length(), 2)

  let dup : Result[Map[String, String], DnfError] = Ok(
    parse_reasons(
      "[packages]\n\"a.x86_64\" = {reason = \"User\"}\n\"a.x86_64\" = {reason = \"Dependency\"}\n",
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(dup is Err(_))

  let no_pkg_table : Result[Map[String, String], DnfError] = Ok(
    parse_reasons("[system]\nfoo = \"bar\"\n"),
  ) catch {
    e => Err(e)
  }
  assert_true(no_pkg_table is Err(_))

  let invalid_rec : Result[Map[String, String], DnfError] = Ok(
    parse_reasons("[packages]\nbad_line\n"),
  ) catch {
    e => Err(e)
  }
  assert_true(invalid_rec is Err(_))
}
