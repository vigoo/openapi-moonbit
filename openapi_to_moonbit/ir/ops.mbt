// Operation IR, media-type classification, parameter/header/part naming,
// and tag grouping (plan 3.7 / 3.8).

///|
#derive(Debug, Eq)
pub(all) struct ParamIR {
  wire : String
  name : String
  location : @spec.ParameterLocation
  style : @spec.ParameterStyle
  explode : Bool
  /// Unwrapped base type (nullability/optionality lives on `presence`).
  type_ : FieldType
  presence : Presence
  default : @spec.Node?
  deprecated : Bool
  constraints : @spec.SchemaConstraints
  docs : Array[String]
}

///|
/// A multipart part (form-data field): binary file parts (`format: binary`)
/// vs JSON/scalar parts.
#derive(Debug, Eq)
pub(all) struct MultipartPartIR {
  wire : String
  name : String
  type_ : FieldType
  required : Bool
  is_binary : Bool
  content_type : String?
  docs : Array[String]
}

///|
#derive(Debug, Eq)
pub(all) enum BodyIR {
  /// `application/json` (or `*+json`) body with its decoded type.
  Json(
    FieldType,
    content_type~ : String,
    required~ : Bool,
    docs~ : Array[String],
  )
  /// `multipart/form-data` with ordered parts.
  Multipart(Array[MultipartPartIR], required~ : Bool, docs~ : Array[String])
  /// `application/x-www-form-urlencoded` with ordered form fields.
  FormUrlEncoded(
    Array[MultipartPartIR],
    required~ : Bool,
    docs~ : Array[String],
  )
  /// `text/*`, `application/xml`, or `*+xml` text body.
  Text(content_type~ : String, required~ : Bool, docs~ : Array[String])
  /// `application/octet-stream` / media binary body.
  Binary(content_type~ : String, required~ : Bool, docs~ : Array[String])
  NoBody
}

///|
#derive(Debug, Eq)
pub(all) struct HeaderIR {
  wire : String
  name : String
  type_ : FieldType
  style : @spec.ParameterStyle
  explode : Bool
  required : Bool
  deprecated : Bool
  docs : Array[String]
}

///|
/// Streaming response protocol kind.
#derive(Debug, Eq)
pub(all) enum StreamKind {
  /// `text/event-stream` (WHATWG Server-Sent Events).
  Sse
  /// `application/x-ndjson` / `application/jsonl` line-delimited JSON items.
  Ndjson(FieldType)
  /// Chunked binary stream (`x-moonbit-stream: binary`).
  Binary
}

///|
/// Normalized classification of a response payload independent of raw `Content-Type` syntax.
#derive(Debug, Eq)
pub(all) enum ResponseBodyKind {
  Empty
  Json(FieldType)
  Binary
  Text
  Stream(StreamKind)
  Other(FieldType?)
}

///|
/// Lowered HTTP or WebSocket response entry for a single status code or wildcard range.
#derive(Debug, Eq)
pub(all) struct ResponseIR {
  status : @spec.StatusCode
  /// Normalized media essence (`"application/json"`, `"application/octet-stream"`,
  /// or `""` when there is no response body).
  content_type : String
  body_kind : ResponseBodyKind
  type_ : FieldType?
  headers : Array[HeaderIR]
  docs : Array[String]
}

///|
/// Lowered API operation (HTTP endpoint or WebSocket upgrade) ready for code generation.
#derive(Debug, Eq)
pub(all) struct OpIR {
  /// Raw `operationId` from the spec.
  operation_id : String
  /// Sanitized, keyword-escaped MoonBit method name.
  method_name : String
  http_method : @spec.HttpMethod
  path : String
  /// Group (file) this operation belongs to after tag grouping.
  group : String
  tags : Array[String]
  summary : String?
  description : String?
  deprecated : Bool
  params : Array[ParamIR]
  body : BodyIR
  responses : Array[ResponseIR]
  /// Security alternatives (OR of AND-groups).
  security : Array[@spec.SecurityAlternative]
  /// Optional operation- or path-level server overrides (empty = inherit document).
  servers : Array[ServerIR]
  docs : Array[String]
}

///|
/// Normalize a `Content-Type` key to its lowercased media essence, stripping
/// any `; charset=...` parameters (`"Application/JSON; charset=utf-8"` ->
/// `"application/json"`).
fn media_essence(content_type : String) -> String {
  let base = match content_type.find(";") {
    Some(idx) => content_type[0:idx].to_owned()
    None => content_type
  }
  base.trim().to_owned().to_lower()
}

///|
fn is_json_media(essence : String) -> Bool {
  essence == "application/json" || essence.has_suffix("+json")
}

///|
fn is_binary_media(essence : String) -> Bool {
  essence == "application/octet-stream" ||
  essence == "application/pdf" ||
  essence == "*/*" ||
  essence.has_prefix("image/") ||
  essence.has_prefix("audio/") ||
  essence.has_prefix("video/")
}

///|
fn is_sse_media(essence : String) -> Bool {
  essence == "text/event-stream"
}

///|
fn is_ndjson_media(essence : String) -> Bool {
  essence == "application/x-ndjson" ||
  essence == "application/jsonl" ||
  essence == "application/ndjson"
}

///|
fn find_stream_ext(extras : Array[(String, @spec.Node)]) -> String? {
  for entry in extras {
    if entry.0 == "x-moonbit-stream" {
      match entry.1 {
        @spec.Str(s) => return Some(s.to_lower())
        _ => ()
      }
    }
  }
  None
}

///|
fn is_text_media(essence : String) -> Bool {
  essence.has_prefix("text/") ||
  essence == "application/xml" ||
  essence.has_suffix("+xml")
}

///|
fn status_key_text(status : @spec.StatusCode) -> String {
  match status {
    @spec.Code(v) => v.to_string()
    @spec.Wildcard(s) => s
    @spec.Default => "default"
  }
}

///|
/// Choose the group for an operation: the non-global tag with the fewest
/// operations overall (ties -> earliest in the operation's tag list);
/// operations carrying only global tags land in the first global tag.
pub fn group_for(
  tags : Array[String],
  tag_counts : Map[String, Int32],
  global_tags~ : Array[String] = [],
) -> String {
  let mut best : String? = None
  let mut best_count : Int32 = 0
  for tag in tags {
    if global_tags.contains(tag) {
      continue
    }
    let count = tag_counts.get(tag).unwrap_or(0)
    match best {
      None => {
        best = Some(tag)
        best_count = count
      }
      Some(_) =>
        if count < best_count {
          best = Some(tag)
          best_count = count
        }
    }
  }
  match best {
    Some(tag) => tag
    None => if tags.is_empty() { "" } else { tags[0] }
  }
}

///|
fn docs_from_option(description : String?) -> Array[String] {
  match description {
    Some(text) => {
      let docs : Array[String] = []
      for line in text.split("\n") {
        let trimmed = line.to_owned().trim_end().to_owned()
        let clean = if trimmed.has_suffix("\r") {
          trimmed[0:trimmed.length() - 1].to_owned().trim_end().to_owned()
        } else {
          trimmed
        }
        docs.push(clean)
      }
      docs
    }
    None => []
  }
}

///|
fn op_pointer(path : String, http_method : @spec.HttpMethod) -> String {
  let method_key = http_method.to_wire().to_lower()
  @spec.pointer_join(@spec.pointer_join("/paths", path), method_key)
}

///|
/// Build the grouped operation IR from the decoded document.
fn IrBuilder::build_operations(self : IrBuilder) -> Unit raise @spec.SpecError {
  // Resolve path-item `$ref`s once up front.
  let resolved_paths : Array[
    (
      String,
      Array[(@spec.HttpMethod, @spec.Operation)],
      Array[@spec.RefOr[@spec.Parameter]],
      Array[@spec.Server],
    ),
  ] = []
  for entry in self.doc.paths {
    let (path, raw_item) = entry
    let (ops, params, servers) = self.resolve_path_item(
      raw_item,
      @spec.pointer_join("/paths", path),
    )
    resolved_paths.push((path, ops, params, servers))
  }
  // Pass 1: tag counts (skipping x-moonbit-ignore operations)
  let tag_counts : Map[String, Int32] = Map([])
  for entry in resolved_paths {
    let (path, ops, _, _) = entry
    for op_entry in ops {
      let (http_method, op) = op_entry
      let ptr = op_pointer(path, http_method)
      if ext_bool(op.extras, "x-moonbit-ignore", ptr, self.diags).unwrap_or(
          false,
        ) {
        continue
      }
      for tag in op.tags {
        tag_counts[tag] = tag_counts.get(tag).unwrap_or(0) + 1
      }
    }
  }
  // Pass 2: lower operations
  let op_namer = @name.Namer::new()
  for path_entry in resolved_paths {
    let (path, item_ops, item_params, item_servers) = path_entry
    for op_entry in item_ops {
      let (http_method, op) = op_entry
      let ptr = op_pointer(path, http_method)
      if ext_bool(op.extras, "x-moonbit-ignore", ptr, self.diags).unwrap_or(
          false,
        ) {
        continue
      }
      let body = self.decode_body(op, ptr)
      let param_namer = @name.Namer::new()
      param_namer.reserve("self")
      if !(body is NoBody) {
        param_namer.reserve("body")
      }
      let params : Array[ParamIR] = []
      // Resolve path-item and operation parameters (including `$ref`s) before
      // deduplicating by `(name, location)` so operation entries replace shared
      // path-item entries cleanly per OAS.
      let resolved_shared : Array[(@spec.Parameter, String)] = []
      for idx, shared_ref in item_params {
        let p_ptr = @spec.pointer_join("/paths", path) +
          "/parameters/" +
          idx.to_string()
        match self.resolve_parameter_ref(shared_ref, p_ptr) {
          Some(p) => resolved_shared.push((p, p_ptr))
          None => ()
        }
      }
      let resolved_own : Array[(@spec.Parameter, String)] = []
      for idx, own_ref in op.parameters {
        let p_ptr = ptr + "/parameters/" + idx.to_string()
        match self.resolve_parameter_ref(own_ref, p_ptr) {
          Some(p) => resolved_own.push((p, p_ptr))
          None => ()
        }
      }
      let merged : Array[(@spec.Parameter, String)] = []
      for shared in resolved_shared {
        let key = (shared.0.name, shared.0.location)
        let mut replaced = false
        for own_entry in resolved_own {
          if (own_entry.0.name, own_entry.0.location) == key {
            replaced = true
            break
          }
        }
        if !replaced {
          merged.push(shared)
        }
      }
      for own in resolved_own {
        merged.push(own)
      }
      for entry in merged {
        let (parameter, param_ptr) = entry
        let mut default_val : @spec.Node? = None
        let mut nullable = false
        let mut param_constraints = @spec.SchemaConstraints::empty()
        let effective_schema : @spec.RefOr[@spec.Schema]? = match
          parameter.schema {
          Some(_) as s => s
          None =>
            match parameter.content {
              [(_, media), ..] => media.schema
              [] => None
            }
        }
        let raw_type : FieldType = match effective_schema {
          Some(schema_ref) =>
            match schema_ref {
              @spec.Item(s) => {
                default_val = s.default
                param_constraints = s.constraints
                if s.nullable {
                  nullable = true
                }
                match unwrap_single_ref_all_of(s) {
                  Some(unwrapped) => {
                    if unwrapped.nullable {
                      nullable = true
                    }
                    if default_val is None {
                      default_val = unwrapped.default
                    }
                    match
                      self.resolve_all_of_ref_name(
                        unwrapped.ref_str,
                        @spec.pointer_join(param_ptr, "schema"),
                      ) {
                      Some(mb_name) => Named(mb_name)
                      None => JsonValue
                    }
                  }
                  None =>
                    match
                      self.field_type_of_schema(
                        s,
                        pointer=@spec.pointer_join(param_ptr, "schema"),
                        name_context="op." +
                          op.operation_id +
                          "." +
                          parameter.name,
                      ) {
                      Some(ft) => ft
                      None => JsonValue
                    }
                }
              }
              @spec.Ref(_) =>
                match
                  self.field_type_of_ref(
                    schema_ref,
                    pointer=@spec.pointer_join(param_ptr, "schema"),
                    name_context="op." + op.operation_id + "." + parameter.name,
                  ) {
                  Some(ft) => ft
                  None => JsonValue
                }
            }
          None => JsonValue
        }
        let (base_type, was_opt) = unwrap_optional_type(raw_type)
        if was_opt {
          nullable = true
        }
        let presence = compute_presence(parameter.required, nullable)
        let param_base = match
          ext_str(parameter.extras, "x-moonbit-name", param_ptr, self.diags) {
          Some(cn) => @name.ident_snake(cn)
          None => @name.ident_snake(parameter.name)
        }
        let param_name = param_namer.unique(param_base)
        params.push({
          wire: parameter.name,
          name: param_name,
          location: parameter.location,
          style: parameter.style.0,
          explode: parameter.style.1,
          type_: base_type,
          presence,
          default: default_val,
          deprecated: parameter.deprecated,
          constraints: param_constraints,
          docs: docs_from_option(parameter.description),
        })
      }
      // Validate `{param}` placeholders in the path template against declared
      // `in: path` parameters (warnings so lenient real-world specs still work).
      let template_vars : Map[String, Unit] = Map([])
      let mut ti : Int32 = 0
      while ti < path.length() {
        if path[ti] == '{' {
          let mut tj = ti + 1
          while tj < path.length() && path[tj] != '}' {
            tj += 1
          }
          if tj < path.length() && tj > ti + 1 {
            template_vars[path[ti + 1:tj].to_owned()] = ()
          }
          ti = tj + 1
        } else {
          ti += 1
        }
      }
      let declared_path_params : Map[String, Unit] = Map([])
      for p in params {
        if p.location is Path {
          declared_path_params[p.wire] = ()
          if !template_vars.contains(p.wire) {
            self.diags.warning(
              "W-unused-path-param",
              ptr,
              "path parameter \"\{p.wire}\" does not appear in path template \"\{path}\"",
            )
          }
        }
      }
      for tv, _ in template_vars {
        if !declared_path_params.contains(tv) {
          self.diags.warning(
            "W-missing-path-param",
            ptr,
            "path template placeholder \"{\{tv}}\" has no matching `in: path` parameter",
          )
        }
      }
      let responses = self.decode_responses(op, ptr)
      let security = match op.security {
        Some(security) => security
        None => self.doc.security
      }
      for alt in security {
        for req in alt.schemes {
          if !self.component_security_schemes.contains(req.scheme) {
            self.diags.warning(
              "W-unknown-security-scheme",
              ptr,
              "security requirement references undeclared security scheme \"\{req.scheme}\"",
            )
          }
        }
      }
      let group = match ext_str(op.extras, "x-moonbit-group", ptr, self.diags) {
        Some(g) => g
        None =>
          group_for(op.tags, tag_counts, global_tags=self.options.global_tags)
      }
      let docs = docs_from_option(op.description)
      match
        ext_str(op.extras, "x-moonbit-deprecated-message", ptr, self.diags) {
        Some(msg) => docs.push("Deprecated: \{msg}")
        None => ()
      }
      let summary_docs = match op.summary {
        Some(summary) => {
          let all = docs.copy()
          all.insert(0, summary)
          all
        }
        None => docs
      }
      let method_base = match
        ext_str(op.extras, "x-moonbit-name", ptr, self.diags) {
        Some(cn) => @name.ident_snake(cn)
        None => @name.ident_snake(op.operation_id)
      }
      let method_name = op_namer.unique(method_base)
      let op_servers = if !op.servers.is_empty() {
        lower_servers(op.servers)
      } else {
        lower_servers(item_servers)
      }
      self.operations.push({
        operation_id: op.operation_id,
        method_name,
        http_method,
        path,
        group,
        tags: op.tags,
        summary: op.summary,
        description: op.description,
        deprecated: op.deprecated,
        params,
        body,
        responses,
        security,
        servers: op_servers,
        docs: summary_docs,
      })
    }
  }
  // Path-prefix fallback grouping for large untagged specs (e.g. Stripe, Discord)
  if tag_counts.is_empty() && self.operations.length() >= 15 {
    let is_version_seg = (seg : String) => {
      let lower = seg.to_lower()
      if lower == "api" || lower == "rest" {
        return true
      }
      if lower.has_prefix("v") && lower.length() >= 2 && lower.length() <= 4 {
        let mut all_digits = true
        for i in 1..<lower.length() {
          let c = lower.code_unit_at(i).to_int()
          if c < '0'.to_int() || c > '9'.to_int() {
            all_digits = false
            break
          }
        }
        return all_digits
      }
      false
    }
    let path_group = (p : String) => {
      for raw_seg in p.split("/") {
        let seg = raw_seg.to_owned()
        if seg.is_empty() || seg.has_prefix("{") || is_version_seg(seg) {
          continue
        }
        return @name.ident_pascal(seg)
      }
      ""
    }
    let distinct : Map[String, Unit] = Map([])
    for op in self.operations {
      if op.group == "" {
        let g = path_group(op.path)
        if g != "" {
          distinct[g] = ()
        }
      }
    }
    if distinct.length() >= 2 {
      for i in 0..<self.operations.length() {
        let op = self.operations[i]
        if op.group == "" {
          self.operations[i] = { ..op, group: path_group(op.path), }
        }
      }
    }
  }
  // Grouping in deterministic first-seen order
  let groups : Map[String, Array[String]] = Map([])
  let group_order : Array[String] = []
  for op in self.operations {
    match groups.get(op.group) {
      Some(ids) => ids.push(op.operation_id)
      None => {
        group_order.push(op.group)
        groups[op.group] = [op.operation_id]
      }
    }
  }
  for g in group_order {
    match groups.get(g) {
      Some(ids) => self.groups.push((g, ids))
      None => ()
    }
  }
}

///|
/// Decode an operation's request body with deterministic content-type priority:
/// JSON (`application/json` / `*+json`) > `multipart/form-data` >
/// `application/octet-stream`.
fn IrBuilder::decode_body(
  self : IrBuilder,
  op : @spec.Operation,
  op_ptr : String,
) -> BodyIR raise @spec.SpecError {
  let body_ref = match op.request_body {
    Some(body_ref) => body_ref
    None => return NoBody
  }
  let body_ptr = @spec.pointer_join(op_ptr, "requestBody")
  let body = match self.resolve_request_body_ref(body_ref, body_ptr) {
    Some(b) => b
    None => return NoBody
  }
  let docs = docs_from_option(body.description)
  // Scan ALL content entries first: JSON > multipart > form-urlencoded > text/xml > binary.
  let mut json_entry : (String, @spec.MediaType)? = None
  let mut multipart_entry : (String, @spec.MediaType)? = None
  let mut form_entry : (String, @spec.MediaType)? = None
  let mut text_entry : (String, @spec.MediaType)? = None
  let mut binary_entry : (String, @spec.MediaType)? = None
  let offered : Array[String] = []
  for entry in body.content {
    let (raw_ct, media) = entry
    let essence = media_essence(raw_ct)
    offered.push(essence)
    if is_json_media(essence) && json_entry is None {
      json_entry = Some((essence, media))
    } else if essence == "multipart/form-data" && multipart_entry is None {
      multipart_entry = Some((essence, media))
    } else if essence == "application/x-www-form-urlencoded" &&
      form_entry is None {
      form_entry = Some((essence, media))
    } else if (is_text_media(essence) || is_ndjson_media(essence)) &&
      text_entry is None {
      text_entry = Some((essence, media))
    } else if is_binary_media(essence) && binary_entry is None {
      binary_entry = Some((essence, media))
    }
  }
  match json_entry {
    Some((essence, media)) =>
      match media.schema {
        Some(schema_ref) =>
          match
            self.field_type_of_ref(
              schema_ref,
              pointer=@spec.pointer_join(
                @spec.pointer_join(body_ptr, "content"),
                essence,
              ),
              name_context="op." + op.operation_id + ".Body",
            ) {
            Some(ft) =>
              return Json(
                ft,
                content_type=essence,
                required=body.required,
                docs~,
              )
            None => return NoBody
          }
        None =>
          return Json(
            JsonValue,
            content_type=essence,
            required=body.required,
            docs~,
          )
      }
    None => ()
  }
  match multipart_entry {
    Some((essence, media)) => {
      let mp_ptr = @spec.pointer_join(
        @spec.pointer_join(body_ptr, "content"),
        essence,
      )
      let mp_schema : @spec.Schema? = match media.schema {
        Some(@spec.Item(s)) => Some(s)
        Some(@spec.Ref(target)) =>
          match self.resolve_schema_ref_component(target.ref_, mp_ptr) {
            Some(comp) => self.lookup_component_schema(comp)
            None => None
          }
        None => None
      }
      match mp_schema {
        Some(schema) => {
          let parts : Array[MultipartPartIR] = []
          let part_namer = @name.Namer::new()
          for prop in schema.properties {
            let (prop_name, prop_ref) = prop
            let part_ptr = @spec.pointer_join(
              @spec.pointer_join(mp_ptr, "properties"),
              prop_name,
            )
            let part_docs = match prop_ref {
              @spec.Item(ps) => docs_from_option(ps.description)
              @spec.Ref(_) => []
            }
            let part_type = match
              self.field_type_of_ref(
                prop_ref,
                pointer=part_ptr,
                name_context="op." + op.operation_id + ".Part." + prop_name,
              ) {
              Some(ft) => {
                let (base, _) = unwrap_optional_type(ft)
                base
              }
              None => JsonValue
            }
            let is_binary = match part_type {
              Prim(Str("binary")) => true
              _ => false
            }
            let mut part_ct : String? = None
            for enc in media.encoding {
              if enc.0 == prop_name {
                part_ct = Some(enc.1)
                break
              }
            }
            parts.push({
              wire: prop_name,
              name: part_namer.unique(@name.ident_snake(prop_name)),
              type_: part_type,
              required: schema.required.contains(prop_name),
              is_binary,
              content_type: part_ct,
              docs: part_docs,
            })
          }
          return Multipart(parts, required=body.required, docs~)
        }
        None => ()
      }
    }
    None => ()
  }
  match form_entry {
    Some((essence, media)) => {
      let form_ptr = @spec.pointer_join(
        @spec.pointer_join(body_ptr, "content"),
        essence,
      )
      let form_schema : @spec.Schema? = match media.schema {
        Some(@spec.Item(s)) => Some(s)
        Some(@spec.Ref(target)) =>
          match self.resolve_schema_ref_component(target.ref_, form_ptr) {
            Some(comp) => self.lookup_component_schema(comp)
            None => None
          }
        None => None
      }
      match form_schema {
        Some(schema) => {
          let parts : Array[MultipartPartIR] = []
          let part_namer = @name.Namer::new()
          for prop in schema.properties {
            let (prop_name, prop_ref) = prop
            let part_ptr = @spec.pointer_join(
              @spec.pointer_join(form_ptr, "properties"),
              prop_name,
            )
            let part_docs = match prop_ref {
              @spec.Item(ps) => docs_from_option(ps.description)
              @spec.Ref(_) => []
            }
            let part_type = match
              self.field_type_of_ref(
                prop_ref,
                pointer=part_ptr,
                name_context="op." + op.operation_id + ".Form." + prop_name,
              ) {
              Some(ft) => {
                let (base, _) = unwrap_optional_type(ft)
                base
              }
              None => Prim(Str(""))
            }
            parts.push({
              wire: prop_name,
              name: part_namer.unique(@name.ident_snake(prop_name)),
              type_: part_type,
              required: schema.required.contains(prop_name),
              is_binary: false,
              content_type: None,
              docs: part_docs,
            })
          }
          return FormUrlEncoded(parts, required=body.required, docs~)
        }
        None => ()
      }
    }
    None => ()
  }
  match text_entry {
    Some((essence, _)) =>
      return Text(content_type=essence, required=body.required, docs~)
    None => ()
  }
  match binary_entry {
    Some((essence, _)) =>
      return Binary(content_type=essence, required=body.required, docs~)
    None => ()
  }
  if !offered.is_empty() {
    let joined = offered.join(", ")
    self.diags.unsupported(
      "W-body-content",
      body_ptr,
      "request body content types [\{joined}] could not be decoded; body dropped",
    )
  }
  NoBody
}

///|
/// Decode an operation's responses, choosing the preferred content type per
/// response (JSON > octet-stream > text/* > first entry) and normalizing media
/// types into `ResponseBodyKind`.
fn IrBuilder::decode_responses(
  self : IrBuilder,
  op : @spec.Operation,
  op_ptr : String,
) -> Array[ResponseIR] raise @spec.SpecError {
  let out : Array[ResponseIR] = []
  let resps_ptr = @spec.pointer_join(op_ptr, "responses")
  for resp_entry in op.responses.entries {
    let (status, response_ref) = resp_entry
    let status_key = status_key_text(status)
    let resp_ptr = @spec.pointer_join(resps_ptr, status_key)
    let response = match self.resolve_response_ref(response_ref, resp_ptr) {
      Some(r) => r
      None => continue
    }
    let resp_stream_ext = find_stream_ext(response.extras)
    let mut stream_pick : (String, @spec.MediaType)? = None
    let mut json_pick : (String, @spec.MediaType)? = None
    let mut octet_pick : (String, @spec.MediaType)? = None
    let mut text_pick : (String, @spec.MediaType)? = None
    let mut first_pick : (String, @spec.MediaType)? = None
    for entry in response.content {
      let (raw_ct, media) = entry
      let essence = media_essence(raw_ct)
      if first_pick is None {
        first_pick = Some((essence, media))
      }
      if (
          is_sse_media(essence) ||
          is_ndjson_media(essence) ||
          find_stream_ext(media.extras) is Some(_)
        ) &&
        stream_pick is None {
        stream_pick = Some((essence, media))
      } else if is_json_media(essence) && json_pick is None {
        json_pick = Some((essence, media))
      } else if is_binary_media(essence) && octet_pick is None {
        octet_pick = Some((essence, media))
      } else if is_text_media(essence) && text_pick is None {
        text_pick = Some((essence, media))
      }
    }
    let chosen = match stream_pick {
      Some(p) => Some(p)
      None =>
        match json_pick {
          Some(p) => Some(p)
          None =>
            match octet_pick {
              Some(p) => Some(p)
              None =>
                match text_pick {
                  Some(p) => Some(p)
                  None => first_pick
                }
            }
        }
    }
    let (content_type, body_kind, type_) : (
      String,
      ResponseBodyKind,
      FieldType?,
    ) = if status is @spec.Code(204) || status is @spec.Code(304) {
      // RFC 9110 §15.3.5 / §15.4.5: 204 No Content and 304 Not Modified
      // cannot carry a message body even if a spec attaches `content`.
      ("", Empty, None)
    } else {
      match chosen {
        None => ("", Empty, None)
        Some((essence, media)) => {
          let ct_ptr = @spec.pointer_join(
            @spec.pointer_join(resp_ptr, "content"),
            essence,
          )
          let decoded_schema : FieldType? = match media.schema {
            Some(schema_ref) =>
              match
                self.field_type_of_ref(
                  schema_ref,
                  pointer=@spec.pointer_join(ct_ptr, "schema"),
                  name_context="op." +
                    op.operation_id +
                    ".Response" +
                    status_key,
                ) {
                Some(ft) => Some(ft)
                None => Some(JsonValue)
              }
            None => None
          }
          let stream_override = match find_stream_ext(media.extras) {
            Some(s) => Some(s)
            None => resp_stream_ext
          }
          match stream_override {
            Some("sse") => (essence, ResponseBodyKind::Stream(Sse), None)
            Some("ndjson") => {
              let ft = decoded_schema.unwrap_or(JsonValue)
              (essence, ResponseBodyKind::Stream(Ndjson(ft)), Some(ft))
            }
            Some("binary") => (essence, ResponseBodyKind::Stream(Binary), None)
            _ =>
              if is_sse_media(essence) {
                (essence, ResponseBodyKind::Stream(Sse), None)
              } else if is_ndjson_media(essence) {
                let ft = decoded_schema.unwrap_or(JsonValue)
                (essence, ResponseBodyKind::Stream(Ndjson(ft)), Some(ft))
              } else if is_json_media(essence) {
                let ft = decoded_schema.unwrap_or(JsonValue)
                (essence, ResponseBodyKind::Json(ft), Some(ft))
              } else if is_binary_media(essence) {
                let ft = decoded_schema.unwrap_or(Prim(Str("binary")))
                (essence, ResponseBodyKind::Binary, Some(ft))
              } else if is_text_media(essence) {
                let ft = decoded_schema.unwrap_or(Prim(Str("")))
                (essence, ResponseBodyKind::Text, Some(ft))
              } else {
                (
                  essence,
                  ResponseBodyKind::Other(decoded_schema),
                  decoded_schema,
                )
              }
          }
        }
      }
    }
    let headers : Array[HeaderIR] = []
    let header_namer = @name.Namer::new()
    let headers_ptr = @spec.pointer_join(resp_ptr, "headers")
    for hdr_entry in response.headers {
      let (header_name, header_ref) = hdr_entry
      let hdr_ptr = @spec.pointer_join(headers_ptr, header_name)
      match self.resolve_header_ref(header_ref, hdr_ptr) {
        None => ()
        Some(header) => {
          let header_type = match header.schema {
            Some(schema_ref) =>
              match
                self.field_type_of_ref(
                  schema_ref,
                  pointer=@spec.pointer_join(hdr_ptr, "schema"),
                  name_context="op." +
                    op.operation_id +
                    ".Header." +
                    header_name,
                ) {
                Some(ft) => {
                  let (base, _) = unwrap_optional_type(ft)
                  base
                }
                None => JsonValue
              }
            None => JsonValue
          }
          headers.push({
            wire: header_name,
            name: header_namer.unique(@name.ident_snake(header_name)),
            type_: header_type,
            style: header.style.0,
            explode: header.style.1,
            required: header.required,
            deprecated: header.deprecated,
            docs: docs_from_option(header.description),
          })
        }
      }
    }
    out.push({
      status,
      content_type,
      body_kind,
      type_,
      headers,
      docs: docs_from_option(Some(response.description)),
    })
  }
  out
}
