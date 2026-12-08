///|
async fn parse_one_rpm(
  input : String,
  reasons : Map[String, String],
  base : Map[String, Unit],
  base_found : Bool,
) -> Array[Package] {
  parse_rpm(input, reasons, base, base_found, fn(_) { true })
}

///|
async test "parse_rpm_includes_untracked_non_base_package" {
  let pkgs = parse_one_rpm(
    "\u{01}patch\tnoarch\t2.7.6-14.fc45\t1024\t1700000000\tGNU patch tool\thttps://example.invalid\n/usr/bin/patch\t33188\n",
    Map([]),
    Map([]),
    true,
  )
  assert_eq(pkgs.length(), 1)
  assert_eq(pkgs[0].reason, "Untracked")
  assert_false(pkgs[0].from_base)
  assert_eq(pkgs[0].commands, ["patch"])
}

///|
async test "parse_rpm_excludes_untracked_base_or_unknown_baseline" {
  let input = "\u{01}patch\tnoarch\t2.7.6-14.fc45\t1024\t1700000000\tGNU patch tool\thttps://example.invalid\n/usr/bin/patch\t33188\n"
  let base : Map[String, Unit] = { "patch.noarch": () }
  let pkgs_base = parse_one_rpm(input, Map([]), base, true)
  assert_eq(pkgs_base.length(), 0)
  let pkgs_unknown = parse_one_rpm(input, Map([]), Map([]), false)
  assert_eq(pkgs_unknown.length(), 0)
}

///|
async test "parse_rpm_excludes_tracked_dependencies" {
  let input = "\u{01}libexample\tx86_64\t1.0-1.fc45\t1024\t1700000000\tA library\thttps://example.invalid\n/usr/lib64/libexample.so\t33188\n"
  let reasons : Map[String, String] = { "libexample.x86_64": "Dependency" }
  let pkgs = parse_one_rpm(input, reasons, Map([]), true)
  assert_eq(pkgs.length(), 0)
}
