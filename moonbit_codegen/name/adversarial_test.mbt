// Adversarial regression tests: every finding from the Phase 1 reviews.

///|
test "reserved words are escaped in value position (review: true/false/self/await/method)" {
  inspect(@name.ident_snake("true"), content="true_")
  inspect(@name.ident_snake("false"), content="false_")
  inspect(@name.ident_snake("self"), content="self_")
  inspect(@name.ident_snake("await"), content="await_")
  inspect(@name.ident_snake("method"), content="method_")
  inspect(@name.ident_snake("alias"), content="alias_")
  inspect(@name.ident_snake("derive"), content="derive_")
  inspect(@name.is_keyword("true"), content="true")
  inspect(@name.is_keyword("false"), content="true")
  inspect(@name.is_keyword("await"), content="true")
  inspect(@name.is_keyword("method"), content="true")
}

///|
test "reserved type name Self is escaped in type position (review)" {
  // `Self` is a reserved type name in MoonBit ("Cannot declare it as type").
  inspect(@name.ident_pascal("self"), content="Self_")
  inspect(@name.ident_pascal("Self"), content="Self_")
}

///|
test "namer defensively sanitizes hostile bases without emitting bare underscore" {
  let namer = @name.Namer::new()
  inspect(namer.unique(""), content="__")
  inspect(namer.unique(""), content="__2")
  inspect(namer.unique("_"), content="__3")
  inspect(namer.unique("a b"), content="a_b")
  inspect(namer.unique("2xx"), content="_2xx")
  inspect(namer.unique("type"), content="type_")
  inspect(namer.unique("method"), content="method_")
  inspect(namer.unique("$float"), content="_float")
  inspect(namer.unique("OAuth2Provider"), content="_OAuth2Provider")
  inspect(namer.unique_type("OAuth2Provider"), content="OAuth2Provider")
}

///|
test "namer still passes clean names through unchanged" {
  let namer = @name.Namer::new()
  inspect(namer.unique("field"), content="field")
  inspect(namer.unique("display_name"), content="display_name")
  inspect(namer.unique_type("OAuth2Provider"), content="OAuth2Provider")
}
