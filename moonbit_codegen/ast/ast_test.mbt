// Direct unit tests for the `ast` package.

///|
test "parse_type parses compound and qualified types" {
  let _ = @ast.parse_type("Map[String, @uuid.UUID]?")
  let _ = @ast.parse_type("(Int32, String) -> Unit raise @json.JsonDecodeError")
  let mut failed = false
  ignore(@ast.parse_type("fn -> ???")) catch {
    @doc.CodegenError(_) => failed = true
  }
  inspect(failed, content="true")
}

///|
test "parse_expr accepts expressions and rejects multi-statement blocks" {
  let _ = @ast.parse_expr("10 + 2")
  let _ = @ast.parse_expr("Map([])")
  let mut failed = false
  ignore(@ast.parse_expr("let a = 1\na")) catch {
    @doc.CodegenError(_) => failed = true
  }
  inspect(failed, content="true")
}

///|
test "item_to_impl rejects Raw and validates type/value identifiers strictly" {
  fn expect_err(item : @doc.Item, substr : String) -> Unit raise {
    let mut msg = ""
    ignore(@ast.item_to_impl(item)) catch {
      @doc.CodegenError(m) => msg = m
    }
    inspect(msg.contains(substr), content="true")
  }

  expect_err(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Raw("pub fn a() -> Unit { () }"),
    ),
    "file_to_impls",
  )
  // Leading underscore is NOT a valid MoonBit UIDENT
  expect_err(
    @doc.struct_item(@doc.DocComment::empty(), {
      name: "_2Xx",
      type_params: [],
      vis: @doc.PubAll,
      fields: [],
      derives: [],
    }),
    "must start with an uppercase letter",
  )
  // Bare underscore is a keyword
  expect_err(
    @doc.struct_item(@doc.DocComment::empty(), {
      name: "Good",
      type_params: [],
      vis: @doc.PubAll,
      fields: [
        {
          name: "_",
          ty: @doc.Name("Int32"),
          mut_: false,
          vis: @doc.Private,
          doc: @doc.DocComment::empty(),
          attrs: [],
        },
      ],
      derives: [],
    }),
    "reserved word",
  )
  // Reserved keyword `method` rejected as field name
  expect_err(
    @doc.struct_item(@doc.DocComment::empty(), {
      name: "Req",
      type_params: [],
      vis: @doc.PubAll,
      fields: [
        {
          name: "method",
          ty: @doc.Name("String"),
          mut_: false,
          vis: @doc.Private,
          doc: @doc.DocComment::empty(),
          attrs: [],
        },
      ],
      derives: [],
    }),
    "reserved word",
  )
  // Using entry must be unqualified
  expect_err(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Using({
        pkg: "fmt",
        entries: ["@fmt.render_file"],
        vis: @doc.Pub,
      }),
    ),
    "not a valid MoonBit identifier",
  )
  // Compound string passed to TypeExpr::Name is rejected
  expect_err(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Alias({
        name: "Bad",
        type_params: [],
        target: @doc.Name("Array[Int32]"),
        vis: @doc.Pub,
      }),
    ),
    "not a valid MoonBit identifier",
  )
}
