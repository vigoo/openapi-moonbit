// ImportSet (implements spec.mbt).

///|
/// A single package import entry (`"path"` or `"path" @alias`).
#derive(Debug, Eq)
pub(all) struct ImportEntry {
  path : String
  alias_ : String?
}

///|
/// The alias an import gets in code when none is explicit: the last path
/// segment.
pub fn ImportEntry::effective_alias(self : ImportEntry) -> String {
  match self.alias_ {
    Some(a) => a
    None => {
      let mut last = self.path
      for seg in self.path.split("/") {
        last = seg.to_owned()
      }
      last
    }
  }
}

///|
/// Deduplicated, collision-checked set of package imports or module
/// dependencies for `moon.pkg` and `moon.mod` emission.
#derive(Debug, Eq)
pub struct ImportSet {
  priv entries : Array[ImportEntry]
}

///|
/// Create an empty `ImportSet`.
pub fn ImportSet::new() -> ImportSet {
  { entries: [], }
}

///|
/// Number of distinct entries in this set.
pub fn ImportSet::length(self : ImportSet) -> Int32 {
  self.entries.length()
}

///|
/// Return a defensive copy of all entries in insertion order.
pub fn ImportSet::copy_entries(self : ImportSet) -> Array[ImportEntry] {
  self.entries.copy()
}

///|
/// Add a package import path with an optional explicit alias (`as_`).
/// Adding the same path with the same effective alias is a no-op; adding the
/// same path with a different alias or a different path with a colliding
/// effective alias raises `CodegenError`.
pub fn ImportSet::add(
  self : ImportSet,
  path : String,
  as_~ : String = "",
) -> Unit raise @doc.CodegenError {
  check_path(path)
  let alias_ = if as_ == "" { None } else { Some(check_alias(as_)) }
  let incoming : ImportEntry = { path, alias_, }
  // Validate the implicit alias shape when no explicit `as_` was provided
  // (allow keywords like `async` in `moonbitlang/core/async`, since `@async`
  // is a valid package alias in MoonBit).
  if alias_ is None {
    ignore(check_implicit_alias(incoming.effective_alias()))
  }
  for entry in self.entries {
    if entry.path == path {
      if entry.effective_alias() != incoming.effective_alias() {
        raise @doc.CodegenError(
          "alias mismatch for \"\{path}\": already imported as \"\{entry.effective_alias()}\", requested \"\{incoming.effective_alias()}\"",
        )
      }
      return
    }
    if entry.effective_alias() == incoming.effective_alias() {
      raise @doc.CodegenError(
        "alias collision: \"\{path}\" wants alias \"\{incoming.effective_alias()}\" but \"\{entry.path}\" already has it",
      )
    }
  }
  self.entries.push(incoming)
}

///|
fn dep_module_name(spec : String) -> String {
  match spec.find("@") {
    Some(idx) => spec[:idx].to_owned()
    None => spec
  }
}

///|
/// Add a module dependency (a `moon.mod` import entry; the path embeds the
/// version, e.g. `moonbitlang/parser@0.4.9`). Dependencies have no aliases,
/// so entries are deduplicated by module name (rejecting conflicting versions
/// of the same module).
pub fn ImportSet::add_dependency(
  self : ImportSet,
  path : String,
) -> Unit raise @doc.CodegenError {
  check_path(path)
  let mod_name = dep_module_name(path)
  for entry in self.entries {
    if entry.path == path {
      return
    }
    if dep_module_name(entry.path) == mod_name {
      raise @doc.CodegenError(
        "conflicting dependency versions for \"\{mod_name}\": already have \"\{entry.path}\", requested \"\{path}\"",
      )
    }
  }
  self.entries.push({ path, alias_: None, })
}

///|
fn check_path(path : String) -> Unit raise @doc.CodegenError {
  if path == "" {
    raise @doc.CodegenError("import path must not be empty")
  }
  for ch in path {
    let code = ch.to_int()
    if code < 32 || code == 0x7F || ch.is_whitespace() || ch is ('"' | '\\') {
      raise @doc.CodegenError("invalid character in import path: \"\{path}\"")
    }
  }
}

///|
fn check_implicit_alias(name : String) -> String raise @doc.CodegenError {
  if name == "" {
    raise @doc.CodegenError(
      "import path must end with a non-empty package name",
    )
  }
  if name[0] is ('A'..<='Z') {
    raise @doc.CodegenError(
      "invalid implicit alias \"\{name}\": must start with a lowercase letter",
    )
  }
  let mut first = true
  for ch in name {
    let is_alpha = ch is ('A'..<='Z' | 'a'..<='z' | '_')
    let is_digit_or_hyphen = ch is ('0'..<='9' | '-')
    if !(is_alpha || (is_digit_or_hyphen && !first)) {
      raise @doc.CodegenError(
        "invalid implicit alias \"\{name}\": must be a package identifier (pass explicit `as_`)",
      )
    }
    first = false
  }
  name
}

///|
fn check_alias(name : String) -> String raise @doc.CodegenError {
  if name == "" {
    raise @doc.CodegenError("explicit alias must not be empty; omit it instead")
  }
  if name[0] is ('A'..<='Z') {
    raise @doc.CodegenError(
      "invalid alias \"\{name}\": must start with a lowercase letter",
    )
  }
  let mut first = true
  for ch in name {
    let is_alpha = ch is ('A'..<='Z' | 'a'..<='z' | '_')
    let is_digit_or_hyphen = ch is ('0'..<='9' | '-')
    if !(is_alpha || (is_digit_or_hyphen && !first)) {
      raise @doc.CodegenError(
        "invalid alias \"\{name}\": must be an identifier",
      )
    }
    first = false
  }
  if @name.is_keyword(name) {
    raise @doc.CodegenError("invalid alias \"\{name}\": reserved keyword")
  }
  name
}

///|
/// Merge package imports from `other` into `self` (enforcing alias rules).
pub fn ImportSet::add_all(
  self : ImportSet,
  other : ImportSet,
) -> Unit raise @doc.CodegenError {
  for entry in other.entries {
    self.add(
      entry.path,
      as_=match entry.alias_ {
        Some(a) => a
        None => ""
      },
    )
  }
}

///|
/// Merge module dependencies from `other` into `self` (path-only dedup).
pub fn ImportSet::add_all_dependencies(
  self : ImportSet,
  other : ImportSet,
) -> Unit raise @doc.CodegenError {
  for entry in other.entries {
    self.add_dependency(entry.path)
  }
}

///|
pub fn ImportSet::emit(
  self : ImportSet,
  suffix~ : String = "",
  sorted~ : Bool = false,
) -> String {
  self.emit_inner(suffix~, sorted~, allow_alias=true)
}

///|
/// Emit a `moon.mod` dependency `import { ... }` block (omitting any aliases).
pub fn ImportSet::emit_dependencies(
  self : ImportSet,
  sorted~ : Bool = false,
) -> String {
  self.emit_inner(suffix="", sorted~, allow_alias=false)
}

///|
fn ImportSet::emit_inner(
  self : ImportSet,
  suffix~ : String,
  sorted~ : Bool,
  allow_alias~ : Bool,
) -> String {
  if self.entries.is_empty() {
    return ""
  }
  let list = self.entries.copy()
  if sorted {
    list.sort_by(fn(a, b) { a.path.compare(b.path) })
  }
  let out = StringBuilder()
  out.write_string("import {\n")
  for entry in list {
    out.write_string("  ")
    out.write_string(quote(entry.path))
    if allow_alias {
      match entry.alias_ {
        Some(a) => {
          out.write_string(" @")
          out.write_string(a)
        }
        None => ()
      }
    }
    out.write_string(",\n")
  }
  out.write_string("}")
  out.write_string(suffix)
  out.to_string()
}
