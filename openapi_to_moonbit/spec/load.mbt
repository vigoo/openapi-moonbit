// Load entry points: source text -> parsed tree + decoded document +
// diagnostics + a resolver wired to the tree.

///|
/// The result of loading an OpenAPI document. `diags.has_errors()` tells
/// callers whether to proceed; the decoded document is returned whenever the
/// document shape was decodable at all.
pub struct LoadedSpec {
  /// The full source tree (for the resolver and extras access).
  node : Node
  doc : OpenApiDoc
  diags : Diagnostics
  /// A resolver over `node`, sharing the diagnostics sink.
  resolver : Resolver
}

///|
fn finish_load(
  node : Node,
  source_issues : Array[SourceIssue],
  mode~ : Mode,
) -> LoadedSpec raise SpecError {
  let diags = Diagnostics::new(mode~)
  for issue in source_issues {
    if issue.code.has_prefix("W-") {
      diags.warning(issue.code, issue.pointer, issue.message)
    } else {
      diags.error(issue.code, issue.pointer, issue.message)
    }
  }
  match decode_document(node, diags) {
    Some(doc) => {
      let resolver = Resolver::new(node, diags)
      { node, doc, diags, resolver, }
    }
    None => {
      let messages = diags.messages().join("; ")
      raise SpecError("document could not be decoded: \{messages}")
    }
  }
}

///|
/// Decode an already-parsed `Node` tree (e.g. after merging specs, applying
/// overlays, or bundling external `$ref`s) into a `LoadedSpec`.
pub fn load_node(
  node : Node,
  mode~ : Mode = Strict,
  pre_diags? : Diagnostics,
) -> LoadedSpec raise SpecError {
  let diags = match pre_diags {
    Some(d) => d
    None => Diagnostics::new(mode~)
  }
  match decode_document(node, diags) {
    Some(doc) => {
      let resolver = Resolver::new(node, diags)
      { node, doc, diags, resolver, }
    }
    None => {
      let messages = diags.messages().join("; ")
      raise SpecError("document could not be decoded: \{messages}")
    }
  }
}

///|
/// Load an OpenAPI document from YAML text.
pub fn load_yaml(
  text : String,
  mode~ : Mode = Strict,
) -> LoadedSpec raise SpecError {
  let (node, issues) = parse_yaml_source(text)
  finish_load(node, issues, mode~)
}

///|
/// Load an OpenAPI document from JSON text.
pub fn load_json(
  text : String,
  mode~ : Mode = Strict,
) -> LoadedSpec raise SpecError {
  let (node, issues) = parse_json_source(text)
  finish_load(node, issues, mode~)
}
