///|
test "parse_dependencies" {
  let got = parse_dependencies(
    "glibc >= 2.38\nrpmlib(CompressedFileNames) <= 3.0.4-1\naardvark.so.1()(64bit)\nglibc >= 2.38\n",
  )
  let want = ["glibc >= 2.38", "aardvark.so.1()(64bit)"]
  assert_eq(got, want)
}

///|
test "parse_required_by" {
  let got = parse_required_by(
    "no package requires example\nexample-1.0-1.fc45.x86_64\nconsumer-1.0-1.fc45.x86_64\nconsumer-1.0-1.fc45.x86_64\n",
    "example.x86_64",
  )
  let want = ["consumer-1.0-1.fc45.x86_64"]
  assert_eq(got, want)
}

///|
test "arch_provides_tag_mapping" {
  assert_eq(arch_provides_tag("x86_64"), Some("(x86-64)"))
  assert_eq(arch_provides_tag("i686"), Some("(x86-32)"))
  assert_eq(arch_provides_tag("aarch64"), Some("(aarch-64)"))
  assert_eq(arch_provides_tag("ppc64le"), Some("(ppc-64)"))
  assert_eq(arch_provides_tag("s390x"), Some("(s390-64)"))
  assert_eq(arch_provides_tag("noarch"), None)
  assert_eq(arch_provides_tag(""), None)
}
