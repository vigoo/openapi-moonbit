// Shared Node -> model decoding primitives, style/explode resolution,
// `$ref` handling, and media-type content decoding.

///|
fn expect_object(
  node : Node,
  pointer : String,
  what : String,
  diags : Diagnostics,
) -> ObjectNode? {
  match node {
    Object(obj) => Some(obj)
    _ => {
      diags.error("E-type", pointer, "\{what} must be an object")
      None
    }
  }
}

///|
fn opt_str(
  obj : ObjectNode,
  key : String,
  pointer : String,
  diags : Diagnostics,
) -> String? {
  match obj.get(key) {
    Some(Str(s)) => Some(s)
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, key),
        "\{key} must be a string",
      )
      None
    }
    None => None
  }
}

///|
/// Decode a required string member: distinguishes missing (`E-missing`) from
/// wrong-typed (`E-type`) so callers never emit duplicate diagnostics or drop
/// elements silently.
fn req_str(
  obj : ObjectNode,
  key : String,
  pointer : String,
  what : String,
  diags : Diagnostics,
) -> String? {
  match obj.get(key) {
    Some(Str(s)) => Some(s)
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, key),
        "\{key} must be a string",
      )
      None
    }
    None => {
      diags.error(
        "E-missing",
        pointer_join(pointer, key),
        "\{what} requires \"\{key}\"",
      )
      None
    }
  }
}

///|
fn opt_bool(
  obj : ObjectNode,
  key : String,
  pointer : String,
  diags : Diagnostics,
) -> Bool? {
  match obj.get(key) {
    Some(Bool(b)) => Some(b)
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, key),
        "\{key} must be a boolean",
      )
      None
    }
    None => None
  }
}

///|
fn opt_str_array(
  obj : ObjectNode,
  key : String,
  pointer : String,
  diags : Diagnostics,
) -> Array[String]? {
  let arr_ptr = pointer_join(pointer, key)
  match obj.get(key) {
    Some(Array(items)) => {
      let out : Array[String] = []
      for i, item in items {
        match item {
          Str(s) => out.push(s)
          _ =>
            diags.error(
              "E-type",
              arr_ptr + "/" + i.to_string(),
              "\{key} entries must be strings",
            )
        }
      }
      Some(out)
    }
    Some(_) => {
      diags.error("E-type", arr_ptr, "\{key} must be an array")
      None
    }
    None => None
  }
}

///|
/// Collect unrecognized members into extras, in source order.
fn collect_extras(
  obj : ObjectNode,
  known : Array[String],
) -> Array[(String, Node)] {
  let extras : Array[(String, Node)] = []
  for entry in obj.entries {
    let (key, value) = entry
    if !known.contains(key) {
      extras.push((key, value))
    }
  }
  extras
}

///|
/// Decode a `$ref` object. Sibling keys are preserved on `RefTarget`; in
/// OpenAPI 3.0 (`!diags.is_oas_31()`), sibling keys also emit `W-ref-siblings`
/// per the OAS 3.0 specification, whereas OAS 3.1 allows them silently.
fn decode_ref(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> RefTarget? {
  match obj.get("$ref") {
    Some(Str(ref_str)) => {
      let sibling_names : Array[String] = []
      let siblings : Array[(String, Node)] = []
      let mut summary : String? = None
      let mut description : String? = None
      for entry in obj.entries {
        let (key, value) = entry
        if key != "$ref" {
          sibling_names.push(key)
          siblings.push((key, value))
          if key == "summary" {
            match value {
              Str(s) => summary = Some(s)
              _ => ()
            }
          } else if key == "description" {
            match value {
              Str(s) => description = Some(s)
              _ => ()
            }
          }
        }
      }
      if !sibling_names.is_empty() && !diags.is_oas_31() {
        let joined = sibling_names.join(", ")
        diags.warning(
          "W-ref-siblings",
          pointer,
          "keys next to $ref are ignored per the OpenAPI spec: \{joined}",
        )
      }
      Some({ ref_: ref_str, summary, description, siblings, })
    }
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, "$ref"),
        "$ref must be a string",
      )
      None
    }
    None => None
  }
}

///|
/// Decode a `ref-or-item` value (schemas, parameters, request bodies,
/// responses, headers, security schemes).
fn[T] decode_ref_or(
  node : Node,
  pointer : String,
  diags : Diagnostics,
  decode_item : (Node, String, Diagnostics) -> T?,
) -> RefOr[T]? {
  match node {
    Object(obj) =>
      if obj.contains("$ref") {
        match decode_ref(obj, pointer, diags) {
          Some(target) => Some(Ref(target))
          None => None
        }
      } else {
        match decode_item(node, pointer, diags) {
          Some(item) => Some(Item(item))
          None => None
        }
      }
    _ => {
      diags.error("E-type", pointer, "expected an object or a $ref")
      None
    }
  }
}

///|
/// Decode an optional `content` object (`mediaType -> MediaType`). Returns
/// `(entries, had_content_key)` so callers don't double-diagnose wrong-typed
/// `content` as missing.
fn decode_opt_content(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> (Array[(String, MediaType)], Bool) {
  let content_ptr = pointer_join(pointer, "content")
  match obj.get("content") {
    Some(Object(content_obj)) =>
      (decode_content(content_obj, content_ptr, diags), true)
    Some(_) => {
      diags.error("E-type", content_ptr, "content must be an object")
      ([], true)
    }
    None => ([], false)
  }
}

///|
fn decode_content(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> Array[(String, MediaType)] {
  let out : Array[(String, MediaType)] = []
  for entry in obj.entries {
    let (media_type, body) = entry
    let media_pointer = pointer_join(pointer, media_type)
    match body {
      Object(body_obj) => {
        let schema : RefOr[Schema]? = match body_obj.get("schema") {
          Some(schema_node) =>
            decode_schema(
              schema_node,
              pointer_join(media_pointer, "schema"),
              diags,
            )
          None => None
        }
        let example = body_obj.get("example")
        let encoding : Array[(String, String)] = []
        match body_obj.get("encoding") {
          Some(Object(enc_obj)) =>
            for enc_entry in enc_obj.entries {
              let (part_name, part_val) = enc_entry
              match part_val {
                Object(part_obj) =>
                  match
                    opt_str(
                      part_obj,
                      "contentType",
                      pointer_join(
                        pointer_join(media_pointer, "encoding"),
                        part_name,
                      ),
                      diags,
                    ) {
                    Some(ct) => encoding.push((part_name, ct))
                    None => ()
                  }
                _ => ()
              }
            }
          _ => ()
        }
        out.push(
          (
            media_type,
            {
              schema,
              example,
              encoding,
              extras: collect_extras(body_obj, ["schema", "example", "encoding"]),
            },
          ),
        )
      }
      _ =>
        diags.error(
          "E-type",
          media_pointer,
          "media type object for \"\{media_type}\" must be an object",
        )
    }
  }
  out
}

///|
/// OAS 3.0.3 §4.7.12.1 default `explode` per style: `form` defaults to `true`,
/// all other styles default to `false`.
fn default_explode(style : ParameterStyle) -> Bool {
  match style {
    Form => true
    Matrix | Label | Simple | SpaceDelimited | PipeDelimited | DeepObject =>
      false
  }
}

///|
/// Resolve effective `(style, explode)` for a parameter or header object.
/// Always evaluates `explode` even when `style` is absent or invalid.
fn decode_style_and_explode(
  obj : ObjectNode,
  default_style : ParameterStyle,
  pointer : String,
  diags : Diagnostics,
) -> (ParameterStyle, Bool) {
  let resolved_style : ParameterStyle = match obj.get("style") {
    Some(Str(style_str)) =>
      match ParameterStyle::of_str(style_str) {
        Some(s) => s
        None => {
          diags.error(
            "E-value",
            pointer_join(pointer, "style"),
            "unknown parameter style \"\{style_str}\"",
          )
          default_style
        }
      }
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, "style"),
        "style must be a string",
      )
      default_style
    }
    None => default_style
  }
  let explode = opt_bool(obj, "explode", pointer, diags).unwrap_or(
    default_explode(resolved_style),
  )
  (resolved_style, explode)
}

///|
/// Decode an optional `servers` array (document, path-item, or operation level)
/// including `variables`.
fn decode_servers(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> Array[Server] {
  let servers_ptr = pointer_join(pointer, "servers")
  match obj.get("servers") {
    Some(Array(server_nodes)) => {
      let out : Array[Server] = []
      for i, server_node in server_nodes {
        let server_pointer = servers_ptr + "/" + i.to_string()
        match server_node {
          Object(server_obj) =>
            match req_str(server_obj, "url", server_pointer, "server", diags) {
              Some(url) => {
                let variables : Array[(String, ServerVariable)] = []
                let vars_ptr = pointer_join(server_pointer, "variables")
                match server_obj.get("variables") {
                  Some(Object(vars_obj)) =>
                    for entry in vars_obj.entries {
                      let (var_name, var_node) = entry
                      let var_ptr = pointer_join(vars_ptr, var_name)
                      match var_node {
                        Object(var_obj) =>
                          match
                            req_str(
                              var_obj, "default", var_ptr, "server variable", diags,
                            ) {
                            Some(default) => {
                              let enum_ = opt_str_array(
                                var_obj, "enum", var_ptr, diags,
                              ).unwrap_or([])
                              let description = opt_str(
                                var_obj, "description", var_ptr, diags,
                              )
                              variables.push(
                                (var_name, { default, enum_, description, }),
                              )
                            }
                            None => ()
                          }
                        _ =>
                          diags.error(
                            "E-type", var_ptr, "server variable must be an object",
                          )
                      }
                    }
                  Some(_) =>
                    diags.error(
                      "E-type", vars_ptr, "server variables must be an object",
                    )
                  None => ()
                }
                out.push({
                  url,
                  description: opt_str(
                    server_obj, "description", server_pointer, diags,
                  ),
                  variables,
                  extras: collect_extras(server_obj, [
                    "url", "description", "variables",
                  ]),
                })
              }
              None => ()
            }
          _ => diags.error("E-type", server_pointer, "server must be an object")
        }
      }
      out
    }
    Some(_) => {
      diags.error("E-type", servers_ptr, "servers must be an array")
      []
    }
    None => []
  }
}
