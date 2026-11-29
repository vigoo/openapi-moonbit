// Smoke tests for the doc model builders.

///|
test "doc comment helpers" {
  let doc = @doc.DocComment::new(["line one.", "", "line two."])
  inspect(doc.is_empty(), content="false")
  inspect(doc.copy_lines().join("|"), content="line one.||line two.")
  inspect(@doc.DocComment::empty().is_empty(), content="true")
}

///|
test "attribute helpers" {
  inspect(@doc.Attribute::derive_from([]) is None, content="true")
  let derived = @doc.Attribute::derive_from(["Debug", "Eq"])
  guard derived is Some(a) else { fail("expected derive attribute") }
  inspect(a.name, content="derive")
  inspect(a.payload is Some(_), content="true")
  let bare = @doc.Attribute::bare("deprecated")
  inspect(bare.name, content="deprecated")
  inspect(bare.payload is None, content="true")
}

///|
test "source file builder" {
  let file = @doc.SourceFile::with_header(["banner"])
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Raw("pub fn a() -> Int32 {\n  1\n}"),
    ),
  )
  inspect(file.length(), content="1")
}
