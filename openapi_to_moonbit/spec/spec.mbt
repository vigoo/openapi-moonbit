// Contract for the `spec` package: YAML/JSON document loading, OpenAPI 3.0
// typed model, cycle-safe `$ref` resolution, and located diagnostics.

///|
/// Create a new diagnostics sink (`Strict` promotes unsupported constructs to
/// errors; `Lenient` keeps them warnings).
declare pub fn Diagnostics::new(mode? : Mode) -> Diagnostics

///|
declare pub fn Diagnostics::is_strict(self : Diagnostics) -> Bool

///|
declare pub fn Diagnostics::set_oas_31(
  self : Diagnostics,
  enabled : Bool,
) -> Unit

///|
declare pub fn Diagnostics::is_oas_31(self : Diagnostics) -> Bool

///|
declare pub fn Diagnostics::copy_items(self : Diagnostics) -> Array[Diagnostic]

///|
declare pub fn Diagnostics::error(
  self : Diagnostics,
  code : String,
  pointer : String,
  message : String,
) -> Unit

///|
declare pub fn Diagnostics::warning(
  self : Diagnostics,
  code : String,
  pointer : String,
  message : String,
) -> Unit

///|
declare pub fn Diagnostics::unsupported(
  self : Diagnostics,
  code : String,
  pointer : String,
  message : String,
) -> Unit

///|
declare pub fn Diagnostics::has_errors(self : Diagnostics) -> Bool

///|
declare pub fn Diagnostics::length(self : Diagnostics) -> Int32

///|
declare pub fn Diagnostics::messages(self : Diagnostics) -> Array[String]

///|
declare pub fn ObjectNode::new() -> ObjectNode

///|
declare pub fn ObjectNode::length(self : ObjectNode) -> Int32

///|
declare pub fn ObjectNode::get(self : ObjectNode, key : String) -> Node?

///|
declare pub fn ObjectNode::contains(self : ObjectNode, key : String) -> Bool

///|
declare pub fn ObjectNode::keys(self : ObjectNode) -> Array[String]

///|
declare pub fn Node::as_str(self : Node) -> String?

///|
declare pub fn Node::as_bool(self : Node) -> Bool?

///|
declare pub fn Node::as_number_text(self : Node) -> String?

///|
declare pub fn Node::as_array(self : Node) -> Array[Node]?

///|
declare pub fn Node::as_object(self : Node) -> ObjectNode?

///|
declare pub fn Node::as_int32(self : Node) -> Int32?

///|
declare pub fn Node::as_int64(self : Node) -> Int64?

///|
declare pub fn Node::as_uint64(self : Node) -> UInt64?

///|
declare pub fn Node::as_double(self : Node) -> Double?

///|
declare pub fn Node::to_json(self : Node) -> @json.Json

///|
declare pub fn json_pointer_escape(segment : String) -> String

///|
declare pub fn json_pointer_unescape(segment : StringView) -> String

///|
declare pub fn pointer_join(pointer : String, segment : String) -> String

///|
declare pub fn parse_yaml_source(
  text : String,
) -> (Node, Array[SourceIssue]) raise SpecError

///|
declare pub fn parse_json_source(
  text : String,
) -> (Node, Array[SourceIssue]) raise SpecError

///|
declare pub fn Resolver::new(root : Node, diags : Diagnostics) -> Resolver

///|
declare pub fn Resolver::resolve(self : Resolver, ref_ : String) -> Node?

///|
declare pub fn Resolver::resolve_ref_chain(
  self : Resolver,
  ref_ : String,
) -> Node?

///|
declare pub fn SchemaConstraints::empty() -> SchemaConstraints

///|
declare pub fn SchemaConstraints::is_empty(self : SchemaConstraints) -> Bool

///|
declare pub fn decode_document(root : Node, diags : Diagnostics) -> OpenApiDoc?

///|
declare pub fn decode_schema(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Schema]?

///|
declare pub fn decode_parameter(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Parameter]?

///|
declare pub fn decode_request_body(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[RequestBody]?

///|
declare pub fn decode_header(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Header]?

///|
declare pub fn decode_response(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Response]?

///|
declare pub fn decode_security_scheme(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[SecurityScheme]?

///|
declare pub fn decode_path_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> PathItem?

///|
declare pub fn decode_path_item_ref(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[PathItem]?

///|
declare pub fn bundle_external_refs(
  root : Node,
  base_uri~ : String = "",
  load_doc : (String) -> String raise SpecError,
  diags : Diagnostics,
) -> Node

///|
declare pub fn merge_documents(docs : Array[Node], diags : Diagnostics) -> Node

///|
declare pub fn apply_overlay(
  doc : Node,
  overlay : Node,
  diags : Diagnostics,
) -> Node

///|
declare pub fn load_node(
  node : Node,
  mode? : Mode,
  pre_diags? : Diagnostics,
) -> LoadedSpec raise SpecError

///|
declare pub fn load_yaml(
  text : String,
  mode? : Mode,
) -> LoadedSpec raise SpecError

///|
declare pub fn load_json(
  text : String,
  mode? : Mode,
) -> LoadedSpec raise SpecError
