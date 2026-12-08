///|
test "package_json_roundtrip_full_and_minimal" {
  let full : Package = {
    name: "fd-find",
    arch: "x86_64",
    evr: "9.1.0-1.fc45",
    summary: "Fast find alternative",
    url: "https://example.invalid/fd",
    size: 2048L,
    install_time: 1700000000L,
    reason: "User",
    commands: ["fd", "fd2"],
    has_desktop: true,
    repo: "updates",
    from_base: true,
    dev_noise: true,
    system_component: true,
  }
  let raw_full = @json.ToJson::to_json(full).stringify()
  let parsed_full : Package = @json.from_json(@json.parse(raw_full))
  assert_eq(parsed_full, full)

  // Empty commands and repo are omitted on serialization and default on decode.
  let minimal : Package = { ..Package::default(), name: "zlib", arch: "x86_64" }
  let json_min = @json.ToJson::to_json(minimal)
  match json_min {
    Object(obj) => {
      assert_false(obj.contains("commands"))
      assert_false(obj.contains("repo"))
    }
    _ => fail("expected JSON object")
  }
  let parsed_min : Package = @json.from_json(@json.parse(json_min.stringify()))
  assert_eq(parsed_min, minimal)
}

///|
test "package_and_cachefile_missing_and_null_fields" {
  let pkg_empty : Package = @json.from_json(@json.parse("{}"))
  assert_eq(pkg_empty, Package::default())

  let pkg_null_cmds : Package = @json.from_json(
    @json.parse("{\"name\":\"bash\",\"commands\":null}"),
  )
  assert_eq(pkg_null_cmds.name, "bash")
  assert_eq(pkg_null_cmds.commands, [])

  let cf_empty : CacheFile = @json.from_json(@json.parse("{}"))
  assert_eq(cf_empty, {
    schema: 0,
    fingerprint: "",
    base_found: false,
    packages: [],
  })

  let cf_null_pkgs : CacheFile = @json.from_json(
    @json.parse("{\"schema\":5,\"fingerprint\":\"abc\",\"packages\":null}"),
  )
  assert_eq(cf_null_pkgs.schema, 5)
  assert_eq(cf_null_pkgs.fingerprint, "abc")
  assert_eq(cf_null_pkgs.base_found, false)
  assert_eq(cf_null_pkgs.packages, [])
}

///|
test "cachefile_roundtrip_and_schema_version" {
  assert_eq(CACHE_SCHEMA, 5)
  let pkg : Package = {
    ..Package::default(),
    name: "ripgrep",
    arch: "x86_64",
    evr: "14.1.0-1.fc45",
    commands: ["rg"],
    repo: "fedora",
  }
  let cf : CacheFile = {
    schema: CACHE_SCHEMA,
    fingerprint: "0123456789abcdef",
    base_found: true,
    packages: [pkg],
  }
  let raw = @json.ToJson::to_json(cf).stringify()
  let decoded : CacheFile = @json.from_json(@json.parse(raw))
  assert_eq(decoded, cf)
  assert_eq(decoded.schema, CACHE_SCHEMA)

  let stale : CacheFile = @json.from_json(
    @json.parse("{\"schema\":4,\"fingerprint\":\"old\",\"base_found\":true}"),
  )
  assert_true(stale.schema != CACHE_SCHEMA)

  let bad_pkg : Result[Package, Error] = Ok(
    @json.from_json(@json.parse("[]")),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_pkg is Err(_))

  let bad_cf : Result[CacheFile, Error] = Ok(
    @json.from_json(@json.parse("123")),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_cf is Err(_))
}
