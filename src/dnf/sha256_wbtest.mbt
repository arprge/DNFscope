///|
test "nist_sha256_vectors" {
  // Empty string
  let h0 = Sha256::new()
  assert_eq(
    h0.finish_hex(),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )

  // "abc"
  let h1 = Sha256::new()
  h1.update_string("abc")
  assert_eq(
    h1.finish_hex(),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )

  // 448-bit (56-byte) message: forces extra padding block
  let h2 = Sha256::new()
  h2.update_string("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
  assert_eq(
    h2.finish_hex(),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
  )

  // 896-bit (112-byte) multi-block message
  let h3 = Sha256::new()
  h3.update_string(
    "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
  )
  assert_eq(
    h3.finish_hex(),
    "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1",
  )

  // One million repetitions of 'a'
  let h4 = Sha256::new()
  let chunk = Bytes::make(1000, b'a')
  for _i = 0; _i < 1000; _i = _i + 1 {
    h4.update(chunk)
  }
  assert_eq(
    h4.finish_hex(),
    "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0",
  )
}

///|
async test "fingerprint_dirs_missing_files_and_changes" {
  let base_dir = "/tmp/dnfscope_fp_wbtest"
  let state_dir = "\{base_dir}/state"
  let db_dir = "\{base_dir}/db"
  if @fs.exists(base_dir) {
    @fs.remove(base_dir, recursive=true)
  }
  @fs.mkdir(state_dir, permission=0o755, recursive=true, allow_existing=true)
  @fs.mkdir(db_dir, permission=0o755, recursive=true, allow_existing=true)

  // Missing rpmdb fails.
  let no_db : Result[String, Error] = Ok(fingerprint_dirs(state_dir, db_dir)) catch {
    e => Err(e)
  }
  assert_true(no_db is Err(_))

  // With rpmdb present and all three TOML files missing, fingerprint succeeds.
  let rpmdb_path = "\{db_dir}/rpmdb.sqlite"
  @fs.write_text(
    rpmdb_path,
    "db-v1",
    create_mode=CreateOrTruncate,
    permission=0o644,
  )
  let fp_missing = fingerprint_dirs(state_dir, db_dir)
  assert_eq(fp_missing.length(), 64)
  // Deterministic when nothing changed.
  let fp_missing_again = fingerprint_dirs(state_dir, db_dir)
  assert_eq(fp_missing_again, fp_missing)

  // Adding packages.toml changes the fingerprint.
  let pkgs_toml = "\{state_dir}/packages.toml"
  @fs.write_text(
    pkgs_toml,
    "[packages]\n",
    create_mode=CreateOrTruncate,
    permission=0o644,
  )
  let fp_with_toml = fingerprint_dirs(state_dir, db_dir)
  assert_true(fp_with_toml != fp_missing)

  // Changing rpmdb size changes the fingerprint.
  @fs.write_text(
    rpmdb_path,
    "db-v1-longer",
    create_mode=CreateOrTruncate,
    permission=0o644,
  )
  let fp_size_changed = fingerprint_dirs(state_dir, db_dir)
  assert_true(fp_size_changed != fp_with_toml)

  // Updating rpmdb mtime with identical size changes the fingerprint.
  @async.sleep(20)
  @fs.write_text(
    rpmdb_path,
    "db-v2-longer",
    create_mode=CreateOrTruncate,
    permission=0o644,
  )
  let fp_mtime_changed = fingerprint_dirs(state_dir, db_dir)
  assert_true(fp_mtime_changed != fp_size_changed)

  @fs.remove(base_dir, recursive=true)
}
