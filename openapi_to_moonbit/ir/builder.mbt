// Private IR builder state, O(N) component schema indexing, pass orchestration,
// and public `build_ir` entry point.

///|
priv struct IrBuilder {
  defs : Array[TypeDef]
  types : Map[String, TypeDef]
  /// Single scoped type-name allocator covering all components and promotions.
  type_namer : @name.Namer
  /// component name -> MoonBit def name ("r#CreateParams" -> "CreateParams").
  component_names : Map[String, String]
  /// Pre-indexed component schemas in O(1) lookup.
  component_schemas : Map[String, @spec.RefOr[@spec.Schema]]
  /// Component names in deterministic document order.
  component_order : Array[String]
  /// Pre-indexed non-schema shared components for O(1) `$ref` lookup.
  component_parameters : Map[String, @spec.RefOr[@spec.Parameter]]
  component_request_bodies : Map[String, @spec.RefOr[@spec.RequestBody]]
  component_responses : Map[String, @spec.RefOr[@spec.Response]]
  component_headers : Map[String, @spec.RefOr[@spec.Header]]
  component_path_items : Map[String, @spec.RefOr[@spec.PathItem]]
  component_security_schemes : Map[String, @spec.RefOr[@spec.SecurityScheme]]
  /// Cached Encoding A discriminator unions: union component -> wrapper names.
  discriminated_unions : Map[String, Array[String]]
  /// Wrapper component -> parent union MoonBit name.
  folded_wrappers : Map[String, String]
  accounting : Array[(String, String)]
  operations : Array[OpIR]
  groups : Array[(String, Array[String])]
  diags : @spec.Diagnostics
  resolver : @spec.Resolver
  options : IrOptions
  doc : @spec.OpenApiDoc
  /// Components currently being lowered (cycle guard + depth limit).
  in_progress : Array[String]
  /// MoonBit type names currently lowering an alias edge (`$ref`, single-ref
  /// `allOf`, single-member `oneOf`/`anyOf`) — detects true cyclic type aliases
  /// without false-positiving on recursive nominal structs.
  alias_in_progress : Array[String]
  /// Cached promoted names for non-component internal JSON pointers (`#/$defs/...`).
  internal_ref_names : Map[String, String]
}

///|
/// Build the full semantic IR from a loaded OpenAPI spec.
pub fn build_ir(
  loaded : @spec.LoadedSpec,
  options~ : IrOptions = IrOptions::default(),
) -> IrModel raise @spec.SpecError {
  let component_schemas : Map[String, @spec.RefOr[@spec.Schema]] = Map([])
  let component_order : Array[String] = []
  let component_parameters : Map[String, @spec.RefOr[@spec.Parameter]] = Map([])
  let component_request_bodies : Map[String, @spec.RefOr[@spec.RequestBody]] = Map([],
  )
  let component_responses : Map[String, @spec.RefOr[@spec.Response]] = Map([])
  let component_headers : Map[String, @spec.RefOr[@spec.Header]] = Map([])
  let component_path_items : Map[String, @spec.RefOr[@spec.PathItem]] = Map([])
  let component_security_schemes : Map[
    String,
    @spec.RefOr[@spec.SecurityScheme],
  ] = Map([])
  match loaded.doc.components {
    Some(components) => {
      for entry in components.schemas {
        let (name, schema_ref) = entry
        if !component_schemas.contains(name) {
          component_order.push(name)
        }
        component_schemas[name] = schema_ref
      }
      for entry in components.parameters {
        component_parameters[entry.0] = entry.1
      }
      for entry in components.request_bodies {
        component_request_bodies[entry.0] = entry.1
      }
      for entry in components.responses {
        component_responses[entry.0] = entry.1
      }
      for entry in components.headers {
        component_headers[entry.0] = entry.1
      }
      for entry in components.path_items {
        component_path_items[entry.0] = entry.1
      }
      for entry in components.security_schemes {
        component_security_schemes[entry.0] = entry.1
      }
    }
    None => ()
  }
  let type_namer = @name.Namer::new()
  type_namer.reserve_builtin_types()
  let builder : IrBuilder = {
    defs: [],
    types: Map([]),
    type_namer,
    component_names: Map([]),
    component_schemas,
    component_order,
    component_parameters,
    component_request_bodies,
    component_responses,
    component_headers,
    component_path_items,
    component_security_schemes,
    discriminated_unions: Map([]),
    folded_wrappers: Map([]),
    accounting: [],
    operations: [],
    groups: [],
    diags: loaded.diags,
    resolver: loaded.resolver,
    options,
    doc: loaded.doc,
    in_progress: [],
    alias_in_progress: [],
    internal_ref_names: Map([]),
  }
  builder.build_components()
  builder.build_operations()
  builder.split_read_write_types()
  builder.finish()
}

///|
fn lower_servers(raw : Array[@spec.Server]) -> Array[ServerIR] {
  let out : Array[ServerIR] = []
  for s in raw {
    let vars : Array[ServerVariableIR] = []
    for entry in s.variables {
      let (name, v) = entry
      vars.push({
        name,
        default: v.default,
        enum_: v.enum_.copy(),
        description: v.description,
      })
    }
    out.push({ url: s.url, description: s.description, variables: vars, })
  }
  out
}

///|
fn IrBuilder::finish(self : IrBuilder) -> IrModel {
  let servers = lower_servers(self.doc.servers)
  let tags : Array[TagIR] = []
  for t in self.doc.tags {
    tags.push({ name: t.name, description: t.description, })
  }
  let security_schemes : Array[SecuritySchemeIR] = []
  match self.doc.components {
    Some(components) =>
      for entry in components.security_schemes {
        let (name, scheme_ref) = entry
        match
          self.resolve_security_scheme_ref(
            scheme_ref,
            @spec.pointer_join("/components/securitySchemes", name),
          ) {
          Some(s) =>
            security_schemes.push({
              name,
              type_: s.type_,
              description: s.description,
            })
          None => ()
        }
      }
    None => ()
  }
  {
    defs: self.defs,
    types: self.types,
    component_names: self.component_names,
    accounting: self.accounting,
    operations: self.operations,
    groups: self.groups,
    diags: self.diags,
    info: {
      title: self.doc.info.title,
      version: self.doc.info.version,
      description: self.doc.info.description,
    },
    servers,
    tags,
    security_schemes,
  }
}

///|
/// Split a `#/components/<section>/<Name>` `$ref` string into `<Name>`,
/// percent-decoding and RFC 6901 unescaping the component name segment.
fn ref_component_in(ref_ : String, section : String) -> String? {
  let prefix = "#/components/\{section}/"
  if ref_.has_prefix(prefix) {
    let rest = ref_[prefix.length():].to_owned()
    if !rest.contains("/") {
      @spec.decode_fragment_segment(rest[:])
    } else {
      None
    }
  } else {
    None
  }
}

///|
/// Split a `$ref` string into its component schema name (None for non-schema
/// or external refs).
fn ref_component(ref_ : String) -> String? {
  ref_component_in(ref_, "schemas")
}

///|
/// Generic cycle-safe component `$ref` resolver for non-schema component maps
/// (`parameters`, `requestBodies`, `responses`, `headers`, `securitySchemes`).
fn[T] IrBuilder::resolve_component_ref(
  self : IrBuilder,
  initial : @spec.RefOr[T],
  section : String,
  kind_label : String,
  table : Map[String, @spec.RefOr[T]],
  decode_item : (@spec.Node, String, @spec.Diagnostics) -> @spec.RefOr[T]?,
  pointer : String,
) -> T? {
  let mut cur = initial
  let mut hops : Int32 = 0
  while hops <= 32 {
    match cur {
      @spec.Item(item) => return Some(item)
      @spec.Ref(target) =>
        match ref_component_in(target.ref_, section) {
          Some(name) =>
            match table.get(name) {
              Some(next) => {
                cur = next
                hops += 1
              }
              None => {
                self.diags.error(
                  "E-dangling-ref",
                  pointer,
                  "$ref points to missing component \{kind_label} \"\{name}\"",
                )
                return None
              }
            }
          None =>
            match self.resolver.resolve_ref_chain(target.ref_) {
              Some(node) =>
                match decode_item(node, pointer, self.diags) {
                  Some(@spec.Item(item)) => return Some(item)
                  _ => return None
                }
              None => return None
            }
        }
    }
  }
  self.diags.error(
    "E-ref-cycle",
    pointer,
    "\{kind_label} $ref chain exceeded maximum depth",
  )
  None
}

///|
fn IrBuilder::resolve_parameter_ref(
  self : IrBuilder,
  param_ref : @spec.RefOr[@spec.Parameter],
  pointer : String,
) -> @spec.Parameter? {
  self.resolve_component_ref(
    param_ref,
    "parameters",
    "parameter",
    self.component_parameters,
    @spec.decode_parameter,
    pointer,
  )
}

///|
fn IrBuilder::resolve_request_body_ref(
  self : IrBuilder,
  body_ref : @spec.RefOr[@spec.RequestBody],
  pointer : String,
) -> @spec.RequestBody? {
  self.resolve_component_ref(
    body_ref,
    "requestBodies",
    "requestBody",
    self.component_request_bodies,
    @spec.decode_request_body,
    pointer,
  )
}

///|
fn IrBuilder::resolve_response_ref(
  self : IrBuilder,
  resp_ref : @spec.RefOr[@spec.Response],
  pointer : String,
) -> @spec.Response? {
  self.resolve_component_ref(
    resp_ref,
    "responses",
    "response",
    self.component_responses,
    @spec.decode_response,
    pointer,
  )
}

///|
fn IrBuilder::resolve_header_ref(
  self : IrBuilder,
  hdr_ref : @spec.RefOr[@spec.Header],
  pointer : String,
) -> @spec.Header? {
  self.resolve_component_ref(
    hdr_ref,
    "headers",
    "header",
    self.component_headers,
    @spec.decode_header,
    pointer,
  )
}

///|
fn IrBuilder::resolve_security_scheme_ref(
  self : IrBuilder,
  scheme_ref : @spec.RefOr[@spec.SecurityScheme],
  pointer : String,
) -> @spec.SecurityScheme? {
  self.resolve_component_ref(
    scheme_ref,
    "securitySchemes",
    "securityScheme",
    self.component_security_schemes,
    @spec.decode_security_scheme,
    pointer,
  )
}

///|
fn IrBuilder::resolve_path_item(
  self : IrBuilder,
  item : @spec.PathItem,
  pointer : String,
) -> (
  Array[(@spec.HttpMethod, @spec.Operation)],
  Array[@spec.RefOr[@spec.Parameter]],
  Array[@spec.Server],
) {
  let visited : Map[String, Unit] = Map([])
  let chain : Array[@spec.PathItem] = [item]
  let mut cur = item
  let mut hops : Int32 = 0
  while hops < 32 {
    let ref_str = match cur.ref_ {
      Some(r) => r
      None => break
    }
    if visited.contains(ref_str) {
      self.diags.error(
        "E-ref-cycle",
        pointer,
        "circular pathItem $ref chain through \"\{ref_str}\"",
      )
      break
    }
    visited[ref_str] = ()
    let next_item : @spec.PathItem? = match
      ref_component_in(ref_str, "pathItems") {
      Some(name) =>
        match self.component_path_items.get(name) {
          Some(@spec.Item(pi)) => Some(pi)
          Some(@spec.Ref(nested)) =>
            match self.resolver.resolve_ref_chain(nested.ref_) {
              Some(node) => @spec.decode_path_item(node, pointer, self.diags)
              None => None
            }
          None => {
            self.diags.error(
              "E-dangling-ref",
              pointer,
              "$ref points to missing component pathItem \"\{name}\"",
            )
            None
          }
        }
      None =>
        match self.resolver.resolve_ref_chain(ref_str) {
          Some(node) => @spec.decode_path_item(node, pointer, self.diags)
          None => None
        }
    }
    match next_item {
      Some(base) => {
        chain.push(base)
        cur = base
        hops += 1
      }
      None => break
    }
  }
  // Merge from deepest base up to the outermost inline PathItem.
  let ops : Array[(@spec.HttpMethod, @spec.Operation)] = []
  let params : Array[@spec.RefOr[@spec.Parameter]] = []
  let mut servers : Array[@spec.Server] = []
  let mut idx = chain.length() - 1
  while idx >= 0 {
    let layer = chain[idx]
    for inline_op in layer.operations {
      let mut replaced = false
      for i in 0..<ops.length() {
        if ops[i].0 == inline_op.0 {
          ops[i] = inline_op
          replaced = true
          break
        }
      }
      if !replaced {
        ops.push(inline_op)
      }
    }
    for p in layer.parameters {
      match self.resolve_parameter_ref(p, pointer) {
        Some(resolved_p) => {
          let mut replaced = false
          for i in 0..<params.length() {
            match self.resolve_parameter_ref(params[i], pointer) {
              Some(existing_p) if existing_p.name == resolved_p.name &&
                existing_p.location == resolved_p.location => {
                params[i] = p
                replaced = true
                break
              }
              _ => ()
            }
          }
          if !replaced {
            params.push(p)
          }
        }
        None => params.push(p)
      }
    }
    if !layer.servers.is_empty() {
      servers = layer.servers
    }
    idx -= 1
  }
  (ops, params, servers)
}

///|
fn IrBuilder::add_def(self : IrBuilder, def : TypeDef) -> Unit {
  let name = def.name()
  if self.types.contains(name) {
    self.diags.error(
      "E-duplicate-type",
      "/components/schemas/\{def.source()}",
      "type name \"\{name}\" already exists (source \{def.source()})",
    )
    return
  }
  self.types[name] = def
  self.defs.push(def)
}

///|
fn IrBuilder::add_json_fallback(
  self : IrBuilder,
  mb_name : String,
  source : String,
  docs~ : Array[String] = [],
) -> Unit {
  self.add_def(
    Alias({
      name: mb_name,
      target: JsonValue,
      docs,
      example: None,
      deprecated: false,
      source,
    }),
  )
}

///|
/// Map a component name to its unique MoonBit PascalCase type name, honoring
/// any `x-moonbit-name` extension on the component schema.
fn IrBuilder::moonbit_component_name(
  self : IrBuilder,
  component : String,
) -> String {
  match self.component_names.get(component) {
    Some(existing) => existing
    None => {
      let preferred = match self.component_schemas.get(component) {
        Some(@spec.Item(s)) =>
          match
            ext_str(
              s.extras,
              "x-moonbit-name",
              "/components/schemas/\{component}",
              self.diags,
            ) {
            Some(custom) => custom
            None => @name.ident_pascal(component)
          }
        _ => @name.ident_pascal(component)
      }
      let mb_name = self.type_namer.unique_type(preferred)
      self.component_names[component] = mb_name
      mb_name
    }
  }
}

///|
/// Reserve a unique promoted type name immediately via `type_namer` (before
/// recursing into child schemas so nested promotions can never collide).
fn IrBuilder::reserve_promotion_name(
  self : IrBuilder,
  name_context : String,
) -> String {
  let mut segments : Array[String] = []
  for segment in name_context.split(".") {
    let s = segment.to_owned()
    if s != "" {
      segments.push(s)
    }
  }
  if !segments.is_empty() && segments[0] == "op" {
    let shifted : Array[String] = []
    for i in 1..<segments.length() {
      shifted.push(segments[i])
    }
    segments = shifted
  }
  let parts : Array[String] = []
  for segment in segments {
    parts.push(@name.ident_pascal(segment))
  }
  let base = if parts.is_empty() { "Promoted" } else { parts.join("") }
  self.type_namer.unique_type(base)
}

///|
/// Look up a component's decoded schema in O(1), chasing component-to-component
/// `$ref` aliases with a bounded hop count. Returns `None` if absent or cyclic.
fn IrBuilder::lookup_component_schema(
  self : IrBuilder,
  component : String,
) -> @spec.Schema? {
  let mut current = component
  let mut hops = 0
  while hops <= 32 {
    match self.component_schemas.get(current) {
      Some(@spec.Item(schema)) => return Some(schema)
      Some(@spec.Ref(target)) =>
        match ref_component(target.ref_) {
          Some(next) => {
            current = next
            hops += 1
          }
          None => return None
        }
      None => return None
    }
  }
  None
}

///|
/// Resolve a `$ref` string to a component schema name, validating that the
/// component exists in `components.schemas` (emits `E-external-ref` or
/// `E-dangling-ref` on failure).
fn IrBuilder::resolve_schema_ref_component(
  self : IrBuilder,
  ref_str : String,
  pointer : String,
) -> String? {
  match ref_component(ref_str) {
    Some(component) =>
      if self.component_schemas.contains(component) {
        Some(component)
      } else {
        self.diags.error(
          "E-dangling-ref",
          pointer,
          "$ref points to missing component schema \"\{component}\"",
        )
        None
      }
    None => {
      self.diags.error(
        "E-external-ref",
        pointer,
        "external or non-schema references are not supported: \"\{ref_str}\"",
      )
      None
    }
  }
}

///|
/// Build all component definitions in 3 passes:
/// 1. Reserve MoonBit names for every component upfront.
/// 2. Detect Encoding A discriminator unions and mark their wrappers folded.
/// 3. Lower every non-folded component in deterministic document order.
fn IrBuilder::build_components(self : IrBuilder) -> Unit raise @spec.SpecError {
  // Pass 1: reserve names
  for name in self.component_order {
    let _ = self.moonbit_component_name(name)
  }
  // Pass 2: detect discriminator unions (Encoding A) once and cache results
  for name in self.component_order {
    match self.lookup_component_schema(name) {
      Some(schema) =>
        match self.detect_discriminator_wrappers(name, schema) {
          Some(wrappers) => {
            self.discriminated_unions[name] = wrappers
            let union_name = self.moonbit_component_name(name)
            for wrapper in wrappers {
              self.folded_wrappers[wrapper] = union_name
            }
          }
          None => ()
        }
      None => ()
    }
  }
  // Pass 3: lower definitions in document order
  for name in self.component_order {
    match self.folded_wrappers.get(name) {
      Some(union_name) =>
        self.accounting.push((name, "folded into \{union_name}"))
      None => {
        let mb_name = self.moonbit_component_name(name)
        self.accounting.push((name, "def \{mb_name}"))
        ignore(self.ensure_component(name))
      }
    }
  }
}

///|
/// Ensure a component's definition exists (lazy, cycle-safe) and return its
/// MoonBit type name.
fn IrBuilder::ensure_component(
  self : IrBuilder,
  component : String,
) -> String raise @spec.SpecError {
  let mb_name = self.moonbit_component_name(component)
  if self.types.contains(mb_name) {
    return mb_name
  }
  // Recursive forward reference: component is currently being lowered.
  for active in self.in_progress {
    if active == component {
      return mb_name
    }
  }
  if self.in_progress.length() > 100 {
    self.diags.error(
      "E-deep-chain",
      "/components/schemas/\{component}",
      "reference chain deeper than 100 while lowering \"\{component}\"; kept as JSON",
    )
    self.add_json_fallback(mb_name, component)
    return mb_name
  }
  self.in_progress.push(component)
  let result = self.build_component_def(component)
  // Pop guard entry
  let mut last = self.in_progress.length() - 1
  while last >= 0 {
    if self.in_progress[last] == component {
      ignore(self.in_progress.remove(last))
      break
    }
    last -= 1
  }
  match result {
    Some(def) => {
      self.add_def(def)
      mb_name
    }
    None => {
      self.add_json_fallback(mb_name, component)
      mb_name
    }
  }
}

///|
fn IrBuilder::pop_alias_guard(self : IrBuilder, mb_name : String) -> Unit {
  let mut last = self.alias_in_progress.length() - 1
  while last >= 0 {
    if self.alias_in_progress[last] == mb_name {
      ignore(self.alias_in_progress.remove(last))
      break
    }
    last -= 1
  }
}

///|
/// Allocate a collision-free open-enum fallback variant name (`"Unknown"` if
/// free, otherwise `"UnknownValue"` / `"UnknownValue2"` / ...).
fn allocate_unknown_variant(namer : @name.Namer) -> String {
  if !namer.is_taken("Unknown") {
    namer.reserve("Unknown")
    "Unknown"
  } else {
    namer.unique_type("UnknownValue")
  }
}
