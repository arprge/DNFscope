///|
test "nevra_key_parsing" {
  assert_eq(nevra_key("fd-find-9.1.0-1.fc45.x86_64"), "fd-find.x86_64")
  assert_eq(
    nevra_key("vim-enhanced-2:9.1.0-1.fc45.x86_64"),
    "vim-enhanced.x86_64",
  )
  assert_eq(nevra_key("gtk+3-3.24.43-1.fc45.noarch"), "gtk+3.noarch")
  assert_eq(nevra_key("libstdc++-14.2.1-3.fc45.i686"), "libstdc++.i686")
  assert_eq(nevra_key(""), "")
  assert_eq(nevra_key("no-arch"), "")
  assert_eq(nevra_key("name-1.0.x86_64"), "")
  assert_eq(nevra_key("-1.0-1.x86_64"), "")
  assert_eq(nevra_key("name-abc:1.0-1.x86_64"), "")
  assert_eq(nevra_key("name-1.0-1:2.x86_64"), "")
  assert_eq(nevra_key("bad/name-1.0-1.x86_64"), "")
}

///|
test "split_fields_and_is_image_build" {
  assert_eq(split_fields("  a\tb\nc\r\nd  "), ["a", "b", "c", "d"])
  assert_eq(split_fields("   \t\n "), [])

  assert_true(is_image_build("dnf5 install --installroot=/mnt bash"))
  assert_true(is_image_build("dnf5 --installroot /mnt/sys install bash"))
  assert_true(is_image_build("dnf5 --config=/etc/kiwi_dnf5.config install"))
  assert_true(is_image_build("dnf5 -c \"/tmp/kiwi_dnf5.config\" install"))
  assert_false(is_image_build("dnf5 install -- --installroot=/mnt"))
  assert_false(is_image_build("dnf5 --installroot -y install bash"))
  assert_false(is_image_build("dnf5 install anaconda installer"))
}

///|
test "add_base_names_and_hist_info_json" {
  let raw = "[{\"id\":1,\"description\":\"dnf5 --installroot=/mnt install\",\"rpmdb_version_begin\":\"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\",\"status\":\"Ok\",\"packages\":[{\"nevra\":\"bash-5.2-1.fc45.x86_64\",\"action\":\"Install\"},{\"nevra\":\"nano-8.0-1.fc45.x86_64\",\"action\":\"Install\"},{\"nevra\":\"nano-8.0-1.fc45.x86_64\",\"action\":\"Remove\"},{\"nevra\":\"glibc-2.40-1.fc45.x86_64\",\"action\":\"Upgrade\"},{\"nevra\":\"sed-4.9-1.fc45.x86_64\",\"action\":\"Ignored\"}]}]"
  let infos : Array[HistInfo] = @json.from_json(@json.parse(raw))
  assert_eq(infos.length(), 1)
  assert_eq(infos[0].id, 1)
  assert_eq(infos[0].rpmdb_begin, EMPTY_RPMDB)
  assert_eq(infos[0].status, "Ok")

  let base : Map[String, Unit] = Map([])
  add_base_names(base, infos[0])
  assert_true(base.contains("bash.x86_64"))
  assert_true(base.contains("glibc.x86_64"))
  assert_true(base.contains("nano.x86_64"))
  assert_false(base.contains("sed.x86_64"))

  let tx2_raw = "{\"id\":2,\"packages\":[{\"nevra\":\"nano-8.0-1.fc45.x86_64\",\"action\":\"Remove\"}]}"
  let tx2 : HistInfo = @json.from_json(@json.parse(tx2_raw))
  add_base_names(base, tx2)
  assert_false(base.contains("nano.x86_64"))
  assert_true(base.contains("bash.x86_64"))

  let empty_info : HistInfo = @json.from_json(
    @json.parse("{\"id\":2,\"packages\":null}"),
  )
  assert_eq(empty_info.id, 2)
  assert_eq(empty_info.packages.length(), 0)
}
