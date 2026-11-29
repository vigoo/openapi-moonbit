// Contract for the `project` package.

///|
/// An import (or dependency) entry: a module/package path plus optional alias.
/// Dependency paths embed the version (`moonbitlang/parser@0.4.9`).
declare pub fn ImportEntry::effective_alias(self : ImportEntry) -> String

///|
/// An ordered set of imports. Adding the same path with the same alias is a
/// no-op; adding a different alias for the same path or a colliding effective
/// alias for a different path raises.
declare pub fn ImportSet::new() -> ImportSet

///|
/// Add a path with an optional explicit alias (`as_`, default: last segment).
declare pub fn ImportSet::add(
  self : ImportSet,
  path : String,
  as_? : String,
) -> Unit raise @doc.CodegenError

///|
/// Add a MODULE DEPENDENCY (a `moon.mod` `import` entry, path embeds the
/// version: `moonbitlang/parser@0.4.9`). Dependencies have no aliases, so
/// paths are only deduplicated by path — use `add` for package imports.
declare pub fn ImportSet::add_dependency(
  self : ImportSet,
  path : String,
) -> Unit raise @doc.CodegenError

///|
/// Merge all package imports of `other` into `self` (alias rules as `add`).
declare pub fn ImportSet::add_all(
  self : ImportSet,
  other : ImportSet,
) -> Unit raise @doc.CodegenError

///|
/// Merge all module dependencies of `other` into `self` (path-only dedup).
declare pub fn ImportSet::add_all_dependencies(
  self : ImportSet,
  other : ImportSet,
) -> Unit raise @doc.CodegenError

///|
/// Number of entries.
declare pub fn ImportSet::length(self : ImportSet) -> Int32

///|
/// Copy of the entries in this set.
declare pub fn ImportSet::copy_entries(self : ImportSet) -> Array[ImportEntry]

///|
/// Emit the `import { ... }` block (empty string when the set is empty).
/// `suffix` is appended to the closing brace (e.g. ` for "test"`).
declare pub fn ImportSet::emit(
  self : ImportSet,
  suffix? : String,
  sorted? : Bool,
) -> String

///|
/// Construct a minimal `MoonMod`.
declare pub fn MoonMod::new(name : String, version : String) -> MoonMod

///|
/// Emit the canonical `moon.mod` text.
declare pub fn MoonMod::emit(self : MoonMod, sorted? : Bool) -> String

///|
/// Construct an empty `MoonPkg`.
declare pub fn MoonPkg::new() -> MoonPkg

///|
/// Emit the canonical `moon.pkg` text.
declare pub fn MoonPkg::emit(self : MoonPkg, sorted? : Bool) -> String

///|
/// Construct a `MoonWork` with the given members.
declare pub fn MoonWork::new(members : Array[String]) -> MoonWork

///|
/// Emit the canonical `moon.work` text.
declare pub fn MoonWork::emit(self : MoonWork) -> String
