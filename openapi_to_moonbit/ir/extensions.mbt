// `x-moonbit-*` OpenAPI vendor extension helpers (plan 7.8).
// Supported extensions:
// - `x-moonbit-name`: string override for type, field, operation, or param name
// - `x-moonbit-group`: string override for operation tag group
// - `x-moonbit-open`: bool override for open string enum / tagged union fallback
// - `x-moonbit-ignore`: bool flag to exclude an operation or optional field
// - `x-moonbit-deprecated-message`: custom deprecation note appended to docs

///|
fn ext_get(extras : Array[(String, @spec.Node)], key : String) -> @spec.Node? {
  for entry in extras {
    if entry.0 == key {
      return Some(entry.1)
    }
  }
  None
}

///|
fn ext_str(
  extras : Array[(String, @spec.Node)],
  key : String,
  pointer : String,
  diags : @spec.Diagnostics,
) -> String? {
  match ext_get(extras, key) {
    Some(@spec.Str(s)) if !s.trim().is_empty() => Some(s.trim().to_owned())
    Some(_) => {
      diags.error(
        "E-extension",
        @spec.pointer_join(pointer, key),
        "\{key} must be a non-empty string",
      )
      None
    }
    None => None
  }
}

///|
fn ext_bool(
  extras : Array[(String, @spec.Node)],
  key : String,
  pointer : String,
  diags : @spec.Diagnostics,
) -> Bool? {
  match ext_get(extras, key) {
    Some(@spec.Bool(b)) => Some(b)
    Some(_) => {
      diags.error(
        "E-extension",
        @spec.pointer_join(pointer, key),
        "\{key} must be a boolean",
      )
      None
    }
    None => None
  }
}
