// Rendering (implements spec.mbt). Note the syntax dependency here is only
// the type of the parameter; node construction stays in `ast`.

///|
/// Work around an upstream `moonbitlang/parser/fmt` bug where breaking a
/// single-parameter arrow function (`x => ...`) onto multiple lines inserts a
/// stray trailing comma before `=>` (`x, => {`). Uses the real MoonBit lexer
/// (`@lexer.tokens_from_string_with_utf16_location`) to strip only genuine
/// `COMMA` tokens immediately preceding `FAT_ARROW` — never touching multiline
/// strings (`#|`/`$|`), interpolated strings, char literals, or comments.
fn fix_arrow_trailing_comma(src : String) -> String {
  if !src.contains(", =>") && !src.contains(",\n") {
    return src
  }
  let lex = @lexer.tokens_from_string_with_utf16_location(comment=false, src[:])
  let toks = lex.tokens
  let n = toks.length()
  let mut drop_ranges : Array[(Int32, Int32)]? = None
  for i in 0..<n {
    if toks[i].0 is @tokens.COMMA {
      let mut j = i + 1
      while j < n && toks[j].0 is @tokens.NEWLINE {
        j += 1
      }
      if j < n && toks[j].0 is @tokens.FAT_ARROW {
        let start = toks[i].1.cnum
        let end = toks[i].2.cnum
        match drop_ranges {
          Some(arr) => arr.push((start, end))
          None => drop_ranges = Some([(start, end)])
        }
      }
    }
  }
  let ranges = match drop_ranges {
    Some(r) => r
    None => return src
  }
  let out = StringBuilder(capacity=src.length())
  let mut cursor : Int32 = 0
  for r in ranges {
    let (s, e) = r
    if s > cursor {
      out.write_substring(src, cursor, s - cursor)
    }
    cursor = e
  }
  if cursor < src.length() {
    out.write_substring(src, cursor, src.length() - cursor)
  }
  out.to_string()
}

///|
/// Render syntax nodes to source (single formatter pass). The formatter's
/// inter-item separator leaves a doubled newline at the end of output; it is
/// trimmed so emitted files end with exactly one trailing newline.
pub fn render_impls(impls : Array[@syntax.Impl]) -> String {
  let raw = @moonfmt.impls_to_string(@list.List(impls))
  let src = fix_arrow_trailing_comma(raw)
  if src.has_suffix("\n\n") {
    src[0:src.length() - 1].to_owned()
  } else {
    src
  }
}

///|
/// Render a `@doc.SourceFile` to formatted MoonBit source text via the AST
/// pipeline (`@ast.file_to_impls` + `@moonfmt`).
pub fn render_file(file : @doc.SourceFile) -> String raise @doc.CodegenError {
  let impls = @ast.file_to_impls(file)
  let header = file.header_lines()
  let out = StringBuilder()
  for line in header {
    if line.contains("\n") || line.contains("\r") {
      raise @doc.CodegenError(
        "header line must not contain newlines; split it into multiple header lines",
      )
    }
    let trimmed = line.trim_end().to_owned()
    if trimmed == "" {
      out.write_string("//\n")
    } else {
      out.write_string("// ")
      out.write_string(trimmed)
      out.write_char('\n')
    }
  }
  let body = render_impls(impls)
  if !header.is_empty() && !body.is_empty() {
    out.write_char('\n')
  }
  out.write_string(body)
  out.to_string()
}

///|
/// Format valid MoonBit source, preserving `//` comments via `@moonfmt.format`.
/// Raises `CodegenError` if `src` does not parse cleanly.
pub fn format_source(src : String) -> String raise @doc.CodegenError {
  ignore(@ast.parse_source(src))
  let raw = @moonfmt.format(src)
  let fixed = fix_arrow_trailing_comma(raw)
  if fixed.has_suffix("\n\n") {
    fixed[0:fixed.length() - 1].to_owned()
  } else {
    fixed
  }
}

///|
/// Return `true` iff `src` parses cleanly and is already canonically formatted.
pub fn is_formatted(src : String) -> Bool {
  try format_source(src) == src catch {
    _ => false
  }
}
