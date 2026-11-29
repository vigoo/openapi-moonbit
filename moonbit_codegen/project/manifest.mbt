// moon.mod / moon.pkg / moon.work models and canonical emission
// (implements spec.mbt).

///|
/// A `moon.mod` manifest. Optional fields are omitted from emission.
#derive(Debug, Eq)
pub(all) struct MoonMod {
  header : Array[String]
  name : String
  version : String
  readme : String?
  repository : String?
  license : String?
  keywords : Array[String]
  description : String?
  preferred_target : String?
  is_private : Bool
  /// Registry dependencies, versions embedded in the path
  /// (`moonbitlang/parser@0.4.9`).
  deps : ImportSet
}

///|
pub fn MoonMod::new(name : String, version : String) -> MoonMod {
  {
    header: [],
    name,
    version,
    readme: None,
    repository: None,
    license: None,
    keywords: [],
    description: None,
    preferred_target: None,
    is_private: false,
    deps: ImportSet::new(),
  }
}

///|
fn quote(s : String) -> String {
  let out = StringBuilder(capacity=s.length() + 2)
  out.write_char('"')
  for ch in s {
    match ch {
      '\\' => out.write_string("\\\\")
      '"' => out.write_string("\\\"")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => {
        let code = ch.to_int()
        if code < 0x20 || code == 0x7F {
          out.write_string("\\u{")
          out.write_string(code.to_string(radix=16))
          out.write_char('}')
        } else {
          out.write_char(ch)
        }
      }
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
fn emit_header_lines(header : Array[String]) -> String? {
  if header.is_empty() {
    return None
  }
  let lines : Array[String] = []
  for raw in header {
    let norm = raw
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\r", new="\n")
    for part in norm.split("\n") {
      let clean = part.to_owned().trim_end().to_owned()
      lines.push(if clean == "" { "//" } else { "// " + clean })
    }
  }
  Some(lines.join("\n"))
}

///|
fn join_blocks(blocks : Array[String]) -> String {
  if blocks.is_empty() {
    ""
  } else {
    blocks.join("\n\n") + "\n"
  }
}

///|
pub fn MoonMod::emit(self : MoonMod, sorted~ : Bool = false) -> String {
  let blocks : Array[String] = []
  match emit_header_lines(self.header) {
    Some(h) => blocks.push(h)
    None => ()
  }
  blocks.push("name = \{quote(self.name)}")
  blocks.push("version = \{quote(self.version)}")
  match self.readme {
    Some(v) => blocks.push("readme = \{quote(v)}")
    None => ()
  }
  match self.repository {
    Some(v) => blocks.push("repository = \{quote(v)}")
    None => ()
  }
  match self.license {
    Some(v) => blocks.push("license = \{quote(v)}")
    None => ()
  }
  if self.keywords.is_empty() {
    blocks.push("keywords = []")
  } else {
    let kw_lines : Array[String] = ["keywords = ["]
    for k in self.keywords {
      kw_lines.push("  \{quote(k)},")
    }
    kw_lines.push("]")
    blocks.push(kw_lines.join("\n"))
  }
  match self.description {
    Some(v) => blocks.push("description = \{quote(v)}")
    None => ()
  }
  match self.preferred_target {
    Some(v) => blocks.push("preferred_target = \{quote(v)}")
    None => ()
  }
  if self.is_private {
    blocks.push("private = true")
  }
  let deps_block = self.deps.emit_dependencies(sorted~)
  if deps_block != "" {
    blocks.push(deps_block)
  }
  join_blocks(blocks)
}

///|
/// Package kind: `pkgtype(kind: ...)` in `moon.pkg`.
#derive(Debug, Eq)
pub(all) enum PkgType {
  Library
  Executable
  ForeignLibrary
}

///|
/// Validate a `#cfg(...)` condition string: must be non-empty, single-line,
/// and have balanced parentheses and double quotes.
fn check_cfg_condition(condition : String) -> Unit raise @doc.CodegenError {
  if condition.trim().is_empty() {
    raise @doc.CodegenError("#cfg condition must not be empty")
  }
  let mut depth : Int32 = 0
  let mut in_str = false
  let mut escaped = false
  for ch in condition {
    if ch is ('\n' | '\r') {
      raise @doc.CodegenError("#cfg condition must not contain newlines")
    }
    if in_str {
      if escaped {
        escaped = false
      } else if ch == '\\' {
        escaped = true
      } else if ch == '"' {
        in_str = false
      }
      continue
    }
    if ch == '"' {
      in_str = true
    } else if ch == '(' {
      depth += 1
    } else if ch == ')' {
      depth -= 1
      if depth < 0 {
        raise @doc.CodegenError(
          "unbalanced ')' in #cfg condition: \"\{condition}\"",
        )
      }
    }
  }
  if in_str || depth != 0 {
    raise @doc.CodegenError("unbalanced #cfg condition: \"\{condition}\"")
  }
}

///|
/// A `#cfg(...)` guarded import block in `moon.pkg`.
#derive(Debug, Eq)
pub(all) struct CfgImport {
  /// Condition inside `#cfg(...)`, e.g. `any(target="native", target="js")`.
  condition : String
  imports : ImportSet
  /// Optional suffix such as ` for "test"`.
  suffix : String
}

///|
/// Construct a validated `CfgImport` block (rejecting newlines or unbalanced
/// parens/quotes in `condition` and restricting `suffix` to `""`,
/// `" for \"test\""`, or `" for \"wbtest\""`).
pub fn CfgImport::new(
  condition : String,
  imports : ImportSet,
  suffix~ : String = "",
) -> CfgImport raise @doc.CodegenError {
  check_cfg_condition(condition)
  if suffix != "" && suffix != " for \"test\"" && suffix != " for \"wbtest\"" {
    raise @doc.CodegenError("invalid CfgImport suffix: \"\{suffix}\"")
  }
  { condition, imports, suffix, }
}

///|
/// A `moon.pkg` manifest.
#derive(Debug, Eq)
pub(all) struct MoonPkg {
  header : Array[String]
  imports : ImportSet
  test_imports : ImportSet
  wbtest_imports : ImportSet
  cfg_imports : Array[CfgImport]
  /// Values for `options("allow-experimental-packages": [...])`.
  mut allow_experimental : Array[String]
  /// File-to-targets map for `options(targets: { "file.mbt": ["js"] })`.
  mut targets : Array[(String, Array[String])]
  /// `warnings = "..."` (e.g. `"-44"`).
  mut warnings : String?
  /// `supported_targets = "..."` expression (`"native+js"`, `"wasm"`).
  mut supported_targets : String?
  mut pkgtype : PkgType?
}

///|
pub fn MoonPkg::new() -> MoonPkg {
  {
    header: [],
    imports: ImportSet::new(),
    test_imports: ImportSet::new(),
    wbtest_imports: ImportSet::new(),
    cfg_imports: [],
    allow_experimental: [],
    targets: [],
    warnings: None,
    supported_targets: None,
    pkgtype: None,
  }
}

///|
pub fn MoonPkg::emit(self : MoonPkg, sorted~ : Bool = false) -> String {
  let blocks : Array[String] = []
  match emit_header_lines(self.header) {
    Some(h) => blocks.push(h)
    None => ()
  }
  let main_imports = self.imports.emit(sorted~)
  if main_imports != "" {
    blocks.push(main_imports)
  }
  let test_imports = self.test_imports.emit(suffix=" for \"test\"", sorted~)
  if test_imports != "" {
    blocks.push(test_imports)
  }
  let wb_imports = self.wbtest_imports.emit(suffix=" for \"wbtest\"", sorted~)
  if wb_imports != "" {
    blocks.push(wb_imports)
  }
  for ci in self.cfg_imports {
    let body = ci.imports.emit(suffix=ci.suffix, sorted~)
    if body != "" {
      blocks.push("#cfg(\{ci.condition})\n\{body}")
    }
  }
  if !self.allow_experimental.is_empty() || !self.targets.is_empty() {
    let opt_lines : Array[String] = ["options("]
    if !self.allow_experimental.is_empty() {
      opt_lines.push("  \"allow-experimental-packages\": [")
      for pkg in self.allow_experimental {
        opt_lines.push("    \{quote(pkg)},")
      }
      opt_lines.push("  ],")
    }
    if !self.targets.is_empty() {
      opt_lines.push("  targets: {")
      for entry in self.targets {
        let (file, tgts) = entry
        let quoted_tgts = tgts.map(quote).join(", ")
        opt_lines.push("    \{quote(file)}: [\{quoted_tgts}],")
      }
      opt_lines.push("  },")
    }
    opt_lines.push(")")
    blocks.push(opt_lines.join("\n"))
  }
  match self.warnings {
    Some(w) => blocks.push("warnings = \{quote(w)}")
    None => ()
  }
  match self.supported_targets {
    Some(t) => blocks.push("supported_targets = \{quote(t)}")
    None => ()
  }
  match self.pkgtype {
    Some(Executable) => blocks.push("pkgtype(kind: \"executable\")")
    Some(ForeignLibrary) => blocks.push("pkgtype(kind: \"foreign_library\")")
    Some(Library) | None => ()
  }
  join_blocks(blocks)
}

///|
/// A `moon.work` workspace manifest.
#derive(Debug, Eq)
pub(all) struct MoonWork {
  header : Array[String]
  members : Array[String]
  preferred_target : String?
}

///|
pub fn MoonWork::new(members : Array[String]) -> MoonWork {
  { header: [], members: members.copy(), preferred_target: None, }
}

///|
pub fn MoonWork::emit(self : MoonWork) -> String {
  let blocks : Array[String] = []
  match emit_header_lines(self.header) {
    Some(h) => blocks.push(h)
    None => ()
  }
  let mem_lines : Array[String] = ["members = ["]
  for m in self.members {
    mem_lines.push("  \{quote(m)},")
  }
  mem_lines.push("]")
  blocks.push(mem_lines.join("\n"))
  match self.preferred_target {
    Some(t) => blocks.push("preferred_target = \{quote(t)}")
    None => ()
  }
  join_blocks(blocks)
}
