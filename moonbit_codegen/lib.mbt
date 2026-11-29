///|
/// Facade re-exports. The full API lives in the subpackages (`name`, `doc`,
/// `ast`, `fmt`, `project`) — import those directly for anything not listed.
pub using @fmt {render_file, format_source}

///|
/// Re-exported scoped identifier allocator from `vigoo/moonbit_codegen/name`.
pub using @name {type Namer}
