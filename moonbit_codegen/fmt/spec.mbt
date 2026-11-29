// Contract for the `fmt` package.

///|
/// Render syntax nodes to formatted MoonBit source via `moonbitlang/parser/fmt`,
/// fixing up the upstream single-param arrow trailing-comma bug using the real
/// MoonBit lexer.
declare pub fn render_impls(impls : Array[@syntax.Impl]) -> String

///|
/// Render a source file: header comment lines, then all items rendered in a
/// single formatter pass.
declare pub fn render_file(
  file : @doc.SourceFile,
) -> String raise @doc.CodegenError

///|
/// Parse-validate and format raw MoonBit source (preserving `//` comments via
/// `moonbitlang/parser/fmt.format`). Raises `CodegenError` if `src` is invalid.
declare pub fn format_source(src : String) -> String raise @doc.CodegenError

///|
/// True when `format_source(src)` succeeds and reproduces `src` byte-for-byte.
declare pub fn is_formatted(src : String) -> Bool
