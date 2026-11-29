// OpenAPI 3.0 Parameter, RequestBody, Header, Response, SecurityRequirement,
// Operation, and PathItem decoding.

///|
pub fn decode_parameter(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Parameter]? {
  decode_ref_or(node, pointer, diags, decode_parameter_item)
}

///|
fn decode_parameter_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> Parameter? {
  let obj = match expect_object(node, pointer, "parameter", diags) {
    Some(value) => value
    None => return None
  }
  let name = match req_str(obj, "name", pointer, "parameter", diags) {
    Some(value) => value
    None => return None
  }
  let location = match obj.get("in") {
    Some(Str(loc_str)) =>
      match ParameterLocation::of_str(loc_str) {
        Some(loc) => loc
        None => {
          diags.error(
            "E-value",
            pointer_join(pointer, "in"),
            "unknown parameter location \"\{loc_str}\"",
          )
          return None
        }
      }
    Some(_) => {
      diags.error("E-type", pointer_join(pointer, "in"), "in must be a string")
      return None
    }
    None => {
      diags.error(
        "E-missing",
        pointer_join(pointer, "in"),
        "parameter requires \"in\"",
      )
      return None
    }
  }
  // OAS 3.0.3 §4.7.12: path parameters MUST have required: true.
  let required = match opt_bool(obj, "required", pointer, diags) {
    Some(false) if location is Path => {
      diags.error(
        "E-value",
        pointer_join(pointer, "required"),
        "path parameter \"\{name}\" must have required: true",
      )
      true
    }
    Some(b) => b
    None => location is Path
  }
  let deprecated = opt_bool(obj, "deprecated", pointer, diags).unwrap_or(false)
  let description = opt_str(obj, "description", pointer, diags)
  let default_style : ParameterStyle = match location {
    Path | Header => Simple
    Query | Cookie => Form
  }
  let style = decode_style_and_explode(obj, default_style, pointer, diags)
  let has_schema_key = obj.contains("schema")
  let schema : RefOr[Schema]? = match obj.get("schema") {
    Some(schema_node) =>
      decode_schema(schema_node, pointer_join(pointer, "schema"), diags)
    None => None
  }
  let (content, has_content_key) = decode_opt_content(obj, pointer, diags)
  if schema is None && content.is_empty() {
    if !has_schema_key && !has_content_key {
      diags.error(
        "E-missing",
        pointer,
        "parameter \"\{name}\" requires a schema or content",
      )
    }
    return None
  }
  Some({
    name,
    location,
    required,
    deprecated,
    description,
    style,
    schema,
    content,
    extras: collect_extras(obj, [
      "name", "in", "required", "deprecated", "description", "style", "explode",
      "schema", "content",
    ]),
  })
}

///|
fn decode_parameter_array(
  obj : ObjectNode,
  key : String,
  pointer : String,
  diags : Diagnostics,
) -> Array[RefOr[Parameter]] {
  let out : Array[RefOr[Parameter]] = []
  let arr_ptr = pointer_join(pointer, key)
  match obj.get(key) {
    Some(Array(items)) =>
      for i, item in items {
        let item_pointer = arr_ptr + "/" + i.to_string()
        match decode_parameter(item, item_pointer, diags) {
          Some(decoded) => out.push(decoded)
          None => ()
        }
      }
    Some(_) => diags.error("E-type", arr_ptr, "\{key} must be an array")
    None => ()
  }
  out
}

///|
pub fn decode_request_body(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[RequestBody]? {
  decode_ref_or(node, pointer, diags, decode_request_body_item)
}

///|
fn decode_request_body_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RequestBody? {
  let obj = match expect_object(node, pointer, "request body", diags) {
    Some(value) => value
    None => return None
  }
  let description = opt_str(obj, "description", pointer, diags)
  let required = opt_bool(obj, "required", pointer, diags).unwrap_or(false)
  let (content, has_content_key) = decode_opt_content(obj, pointer, diags)
  if content.is_empty() {
    if !has_content_key {
      diags.error("E-missing", pointer, "request body requires content")
    }
    return None
  }
  Some({
    description,
    required,
    content,
    extras: collect_extras(obj, ["description", "required", "content"]),
  })
}

///|
pub fn decode_header(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Header]? {
  decode_ref_or(node, pointer, diags, decode_header_item)
}

///|
fn decode_header_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> Header? {
  let obj = match expect_object(node, pointer, "header", diags) {
    Some(value) => value
    None => return None
  }
  let style = decode_style_and_explode(obj, Simple, pointer, diags)
  let schema : RefOr[Schema]? = match obj.get("schema") {
    Some(schema_node) =>
      decode_schema(schema_node, pointer_join(pointer, "schema"), diags)
    None => None
  }
  Some({
    required: opt_bool(obj, "required", pointer, diags).unwrap_or(false),
    deprecated: opt_bool(obj, "deprecated", pointer, diags).unwrap_or(false),
    description: opt_str(obj, "description", pointer, diags),
    style,
    schema,
    extras: collect_extras(obj, [
      "required", "deprecated", "description", "schema", "style", "explode",
    ]),
  })
}

///|
pub fn decode_response(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Response]? {
  decode_ref_or(node, pointer, diags, decode_response_item)
}

///|
fn decode_response_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> Response? {
  let obj = match expect_object(node, pointer, "response", diags) {
    Some(value) => value
    None => return None
  }
  let description = match
    req_str(obj, "description", pointer, "response", diags) {
    Some(d) => d
    None => ""
  }
  let headers : Array[(String, RefOr[Header])] = []
  let headers_ptr = pointer_join(pointer, "headers")
  match obj.get("headers") {
    Some(Object(headers_obj)) =>
      for entry in headers_obj.entries {
        let (key, header_node) = entry
        let header_pointer = pointer_join(headers_ptr, key)
        match decode_header(header_node, header_pointer, diags) {
          Some(decoded) => headers.push((key, decoded))
          None => ()
        }
      }
    Some(_) => diags.error("E-type", headers_ptr, "headers must be an object")
    None => ()
  }
  let (content, _) = decode_opt_content(obj, pointer, diags)
  Some({
    description,
    headers,
    content,
    extras: collect_extras(obj, ["description", "headers", "content"]),
  })
}

///|
/// Decode OpenAPI `security` array preserving OR-of-AND semantics and empty
/// `{}` optional-auth entries.
fn decode_security_requirements(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> Array[SecurityAlternative] {
  let out : Array[SecurityAlternative] = []
  match node {
    Array(entries) =>
      for i, entry in entries {
        let entry_pointer = pointer + "/" + i.to_string()
        match entry {
          Object(schemes_obj) => {
            let schemes : Array[SecurityRequirement] = []
            let mut valid_alt = true
            for pair in schemes_obj.entries {
              let (scheme, scopes_node) = pair
              let scheme_ptr = pointer_join(entry_pointer, scheme)
              match scopes_node {
                Array(items) => {
                  let names : Array[String] = []
                  let mut ok = true
                  for j, item in items {
                    match item {
                      Str(s) => names.push(s)
                      _ => {
                        ok = false
                        diags.error(
                          "E-type",
                          scheme_ptr + "/" + j.to_string(),
                          "security scopes must be strings",
                        )
                      }
                    }
                  }
                  if ok {
                    schemes.push({ scheme, scopes: names, })
                  } else {
                    valid_alt = false
                  }
                }
                _ => {
                  valid_alt = false
                  diags.error(
                    "E-type", scheme_ptr, "security requirement must map to an array",
                  )
                }
              }
            }
            if valid_alt {
              out.push({ schemes, })
            }
          }
          _ =>
            diags.error(
              "E-type", entry_pointer, "security requirement must be an object",
            )
        }
      }
    _ => diags.error("E-type", pointer, "security must be an array")
  }
  out
}

///|
/// Synthesize a deterministic fallback `operationId` from an operation's JSON
/// pointer (e.g. `/paths/~1v1~1users~1{id}/get` -> `get_v1_users_id`) when
/// the spec omits the optional `operationId` field (OpenAPI §4.7.10).
fn synthesize_operation_id(pointer : String) -> String {
  let raw_segs : Array[String] = []
  for seg in pointer.split("/") {
    let s = seg.to_owned()
    if !s.is_empty() {
      raw_segs.push(json_pointer_unescape(s[:]))
    }
  }
  if raw_segs.length() >= 3 {
    let http_method = raw_segs[raw_segs.length() - 1]
    let path_str = raw_segs[raw_segs.length() - 2]
    let parts : Array[String] = [http_method]
    for pseg in path_str.split("/") {
      let clean = pseg
        .to_owned()
        .replace_all(old="{", new="")
        .replace_all(old="}", new="")
        .replace_all(old=".", new="_")
        .replace_all(old="-", new="_")
      if !clean.is_empty() {
        parts.push(clean)
      }
    }
    return parts.join("_")
  }
  "operation"
}

///|
fn decode_operation(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> Operation? {
  let obj = match expect_object(node, pointer, "operation", diags) {
    Some(value) => value
    None => return None
  }
  let operation_id = match opt_str(obj, "operationId", pointer, diags) {
    Some(id) if !id.trim().is_empty() => id
    _ => synthesize_operation_id(pointer)
  }
  let parameters = decode_parameter_array(obj, "parameters", pointer, diags)
  let request_body : RefOr[RequestBody]? = match obj.get("requestBody") {
    Some(body_node) =>
      decode_request_body(
        body_node,
        pointer_join(pointer, "requestBody"),
        diags,
      )
    None => None
  }
  let responses_ptr = pointer_join(pointer, "responses")
  let responses : Responses = match obj.get("responses") {
    Some(Object(responses_obj)) => {
      let entries : Array[(StatusCode, RefOr[Response])] = []
      let resp_extras : Array[(String, Node)] = []
      for pair in responses_obj.entries {
        let (code_key, response_node) = pair
        if code_key.has_prefix("x-") {
          resp_extras.push((code_key, response_node))
          continue
        }
        let response_pointer = pointer_join(responses_ptr, code_key)
        match StatusCode::of_key(code_key) {
          Some(code) =>
            match decode_response(response_node, response_pointer, diags) {
              Some(decoded) => entries.push((code, decoded))
              None => ()
            }
          None =>
            diags.error(
              "E-value",
              response_pointer,
              "invalid status code key \"\{code_key}\"",
            )
        }
      }
      if entries.is_empty() && responses_obj.entries.is_empty() {
        diags.error(
          "E-missing", responses_ptr, "operation requires at least one response",
        )
      }
      { entries, extras: resp_extras, }
    }
    Some(_) => {
      diags.error("E-type", responses_ptr, "responses must be an object")
      { entries: [], extras: [], }
    }
    None => {
      diags.warning(
        "W-missing-responses", responses_ptr, "operation omits \"responses\"; returning raw Response",
      )
      { entries: [], extras: [], }
    }
  }
  let security : Array[SecurityAlternative]? = match obj.get("security") {
    Some(security_node) =>
      Some(
        decode_security_requirements(
          security_node,
          pointer_join(pointer, "security"),
          diags,
        ),
      )
    None => None
  }
  let servers = decode_servers(obj, pointer, diags)
  Some({
    operation_id,
    summary: opt_str(obj, "summary", pointer, diags),
    description: opt_str(obj, "description", pointer, diags),
    tags: opt_str_array(obj, "tags", pointer, diags).unwrap_or([]),
    deprecated: opt_bool(obj, "deprecated", pointer, diags).unwrap_or(false),
    servers,
    parameters,
    request_body,
    responses,
    security,
    extras: collect_extras(obj, [
      "operationId", "summary", "description", "tags", "deprecated", "servers", "parameters",
      "requestBody", "responses", "security",
    ]),
  })
}

///|
pub fn decode_path_item_ref(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[PathItem]? {
  decode_ref_or(node, pointer, diags, decode_path_item)
}

///|
pub fn decode_path_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> PathItem? {
  let obj = match expect_object(node, pointer, "path item", diags) {
    Some(value) => value
    None => return None
  }
  let ref_ = opt_str(obj, "$ref", pointer, diags)
  let servers = decode_servers(obj, pointer, diags)
  let operations : Array[(HttpMethod, Operation)] = []
  let parameters = decode_parameter_array(obj, "parameters", pointer, diags)
  for entry in obj.entries {
    let (key, value) = entry
    match HttpMethod::of_key(key) {
      Some(http_method) =>
        match decode_operation(value, pointer_join(pointer, key), diags) {
          Some(operation) => operations.push((http_method, operation))
          None => ()
        }
      None => ()
    }
  }
  Some({
    ref_,
    summary: opt_str(obj, "summary", pointer, diags),
    description: opt_str(obj, "description", pointer, diags),
    servers,
    operations,
    parameters,
    extras: collect_extras(obj, [
      "$ref", "summary", "description", "servers", "parameters", "get", "put", "post",
      "delete", "options", "head", "patch", "trace",
    ]),
  })
}
