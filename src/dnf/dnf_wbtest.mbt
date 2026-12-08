///|
test "sha256_vectors" {
  let h0 = Sha256::new()
  assert_eq(h0.finish_hex(), EMPTY_RPMDB)
  let h1 = Sha256::new()
  h1.update_string("abc")
  assert_eq(
    h1.finish_hex(),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
}

///|
test "parse_reasons_valid_and_errors" {
  let toml = "# comment\n[packages]\n\"fd-find.x86_64\" = {reason = \"User\"}\n\"glibc.x86_64\" = { reason = \"Dependency\", }\n"
  let reasons = parse_reasons(toml)
  assert_eq(reasons.get("fd-find.x86_64"), Some("User"))
  assert_eq(reasons.get("glibc.x86_64"), Some("Dependency"))
  let missing_section : Result[Map[String, String], DnfError] = Ok(
    parse_reasons("\"a.x86_64\" = {reason = \"User\"}\n"),
  ) catch {
    e => Err(e)
  }
  assert_true(missing_section is Err(_))
  let bad_line : Result[Map[String, String], DnfError] = Ok(
    parse_reasons("[packages]\nbad = 1\n"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_line is Err(_))
}

///|
test "nevra_key_and_image_build" {
  assert_eq(nevra_key("fd-find-9.1.0-1.fc45.x86_64"), "fd-find.x86_64")
  assert_eq(
    nevra_key("vim-enhanced-2:9.1.0-1.fc45.x86_64"),
    "vim-enhanced.x86_64",
  )
  assert_eq(nevra_key("invalid"), "")
  assert_true(is_image_build("dnf5 install --installroot=/mnt bash"))
  assert_true(is_image_build("dnf5 --config /etc/kiwi_dnf5.config install"))
  assert_false(is_image_build("dnf5 install anaconda"))
}

///|
test "cache_file_json_roundtrip" {
  let pkg : Package = {
    ..Package::default(),
    name: "fd-find",
    arch: "x86_64",
    evr: "9.1.0-1.fc45",
    summary: "Simple, fast and user-friendly alternative to find",
    size: 2048L,
    install_time: 1700000000L,
    reason: "User",
    commands: ["fd"],
    repo: "updates",
  }
  let cf : CacheFile = {
    schema: CACHE_SCHEMA,
    fingerprint: "deadbeef",
    base_found: true,
    packages: [pkg],
  }
  let raw = @json.ToJson::to_json(cf).stringify()
  let parsed : CacheFile = @json.from_json(@json.parse(raw))
  assert_eq(parsed, cf)
}

///|
test "filter_and_sort_and_kind_wrapping" {
  assert_eq(KindPkg.next(1), KindAll)
  assert_eq(KindAll.next(-1), KindPkg)
  let app : Package = {
    ..Package::default(),
    name: "firefox",
    arch: "x86_64",
    has_desktop: true,
    install_time: 100L,
  }
  let cli : Package = {
    ..Package::default(),
    name: "fd-find",
    arch: "x86_64",
    commands: ["fd"],
    install_time: 200L,
  }
  let lib : Package = {
    ..Package::default(),
    name: "zlib",
    arch: "x86_64",
    install_time: 300L,
  }
  let (visible, counts) = filter_and_sort(
    [app, cli, lib],
    Filters::default(),
    KindAll,
    "",
    SortDate,
    true,
  )
  assert_eq(counts[0], 2)
  assert_eq(counts[1], 1)
  assert_eq(counts[2], 1)
  assert_eq(counts[3], 0)
  assert_eq(visible.length(), 2)
  assert_eq(visible[0].name, "fd-find")
  assert_eq(visible[1].name, "firefox")
}
