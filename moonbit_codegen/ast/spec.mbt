// Contract for the `ast` package: bridges `doc` to `moonbitlang/parser/syntax`.

///|
/// Zeroed source location attached to synthesized nodes.
declare pub fn dummy_loc() -> @basic.Location

///|
/// Convert one `doc.Item` to a syntax `Impl`. Raises `CodegenError` on `Raw`
/// items (use `file_to_impls` for those) or when an embedded raw body fails to
/// parse or an identifier is invalid.
declare pub fn item_to_impl(
  item : @doc.Item,
) -> @syntax.Impl raise @doc.CodegenError

///|
/// Convert a `doc.SourceFile` to its flat list of syntax `Impl`s. `Raw` items
/// are parsed and expanded inline (with doc-comment delimiters normalized).
declare pub fn file_to_impls(
  file : @doc.SourceFile,
) -> Array[@syntax.Impl] raise @doc.CodegenError

///|
/// Parse a MoonBit source snippet into top-level `Impl`s. Raises `CodegenError`
/// carrying the parser diagnostics if any report is produced.
declare pub fn parse_source(
  src : String,
) -> Array[@syntax.Impl] raise @doc.CodegenError

///|
/// Parse a MoonBit source snippet and normalize doc-comment delimiters so
/// re-rendering through `parser/fmt` is idempotent.
declare pub fn parse_source_normalized(
  src : String,
) -> Array[@syntax.Impl] raise @doc.CodegenError

///|
/// Parse a function body (statements + final expression) into a syntax `Expr`.
declare pub fn parse_body_expr(
  src : String,
) -> @syntax.Expr raise @doc.CodegenError

///|
/// Parse a single expression (for `let` RHS or parameter default values).
declare pub fn parse_expr(src : String) -> @syntax.Expr raise @doc.CodegenError

///|
/// Parse a MoonBit type expression (`Map[String, Int32]?`) into a syntax `Type`.
declare pub fn parse_type(src : String) -> @syntax.Type raise @doc.CodegenError
