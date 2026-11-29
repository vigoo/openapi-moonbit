// OpenAPI 3.0 / 3.1 Schema and Discriminator decoding.

///|
fn empty_boolean_schema(allowed : Bool) -> Schema {
  let extras : Array[(String, Node)] = if allowed {
    []
  } else {
    [("$booleanSchema", Bool(false))]
  }
  {
    type_: None,
    types: [],
    format: None,
    title: None,
    description: None,
    enum_: None,
    const_: None,
    items: None,
    properties: [],
    required: [],
    additional_properties: None,
    all_of: None,
    one_of: None,
    any_of: None,
    not: None,
    nullable: false,
    read_only: false,
    write_only: false,
    constraints: SchemaConstraints::empty(),
    discriminator: None,
    default: None,
    example: None,
    examples: [],
    deprecated: false,
    extras,
  }
}

///|
pub fn decode_schema(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[Schema]? {
  // OpenAPI 3.1 / JSON Schema 2020-12 boolean schemas (`true` / `false`).
  match node {
    Bool(b) => return Some(Item(empty_boolean_schema(b)))
    _ => ()
  }
  decode_ref_or(node, pointer, diags, decode_schema_item)
}

///|
fn decode_schema_type(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> (String?, Array[String], Bool) {
  let type_ptr = pointer_join(pointer, "type")
  match obj.get("type") {
    None => (None, [], false)
    Some(Str(s)) => (Some(s), [s], s == "null")
    Some(Array(items)) => {
      let types : Array[String] = []
      let non_null : Array[String] = []
      let mut has_null = false
      for i, item in items {
        match item {
          Str(s) => {
            types.push(s)
            if s == "null" {
              has_null = true
            } else {
              non_null.push(s)
            }
          }
          _ =>
            diags.error(
              "E-type",
              type_ptr + "/" + i.to_string(),
              "type array entries must be strings",
            )
        }
      }
      let primary : String? = if non_null.length() == 1 {
        Some(non_null[0])
      } else if non_null.is_empty() && has_null {
        Some("null")
      } else {
        None
      }
      (primary, types, has_null)
    }
    Some(_) => {
      diags.error("E-type", type_ptr, "type must be a string or string array")
      (None, [], false)
    }
  }
}

///|
/// True if `s` is a valid JSON number literal (accepts stringified 64-bit
/// integers produced by `bobzhang/yaml` when values exceed `Int32::MAX`).
fn is_json_number_text(s : String) -> Bool {
  let len = s.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  if s.code_unit_at(i).to_int() == 0x2D {
    i += 1
    if i >= len {
      return false
    }
  }
  let int_start = i
  while i < len {
    let c = s.code_unit_at(i).to_int()
    if c >= 0x30 && c <= 0x39 {
      i += 1
    } else {
      break
    }
  }
  if i == int_start {
    return false
  }
  if i < len && s.code_unit_at(i).to_int() == 0x2E {
    i += 1
    let frac_start = i
    while i < len {
      let c = s.code_unit_at(i).to_int()
      if c >= 0x30 && c <= 0x39 {
        i += 1
      } else {
        break
      }
    }
    if i == frac_start {
      return false
    }
  }
  if i < len &&
    (s.code_unit_at(i).to_int() == 0x65 || s.code_unit_at(i).to_int() == 0x45) {
    i += 1
    if i < len &&
      (s.code_unit_at(i).to_int() == 0x2B || s.code_unit_at(i).to_int() == 0x2D) {
      i += 1
    }
    let exp_start = i
    while i < len {
      let c = s.code_unit_at(i).to_int()
      if c >= 0x30 && c <= 0x39 {
        i += 1
      } else {
        break
      }
    }
    if i == exp_start {
      return false
    }
  }
  i == len
}

///|
fn opt_num_text(
  obj : ObjectNode,
  key : String,
  pointer : String,
  diags : Diagnostics,
) -> String? {
  match obj.get(key) {
    Some(Number(raw)) => Some(raw)
    Some(Str(raw)) if is_json_number_text(raw) => Some(raw)
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, key),
        "\{key} must be a number",
      )
      None
    }
    None => None
  }
}

///|
fn opt_non_neg_int(
  obj : ObjectNode,
  key : String,
  pointer : String,
  diags : Diagnostics,
) -> Int32? {
  match obj.get(key) {
    Some(node) =>
      match node.as_int32() {
        Some(v) if v >= 0 => Some(v)
        _ => {
          diags.error(
            "E-type",
            pointer_join(pointer, key),
            "\{key} must be a non-negative integer",
          )
          None
        }
      }
    None => None
  }
}

///|
fn decode_constraints(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> SchemaConstraints {
  let mut minimum = opt_num_text(obj, "minimum", pointer, diags)
  let mut maximum = opt_num_text(obj, "maximum", pointer, diags)
  let mut exclusive_minimum : String? = None
  match obj.get("exclusiveMinimum") {
    Some(Bool(true)) => {
      exclusive_minimum = minimum
      minimum = None
    }
    Some(Bool(false)) | None => ()
    Some(Number(raw)) => exclusive_minimum = Some(raw)
    Some(Str(raw)) if is_json_number_text(raw) => exclusive_minimum = Some(raw)
    Some(_) =>
      diags.error(
        "E-type",
        pointer_join(pointer, "exclusiveMinimum"),
        "exclusiveMinimum must be a boolean or number",
      )
  }
  let mut exclusive_maximum : String? = None
  match obj.get("exclusiveMaximum") {
    Some(Bool(true)) => {
      exclusive_maximum = maximum
      maximum = None
    }
    Some(Bool(false)) | None => ()
    Some(Number(raw)) => exclusive_maximum = Some(raw)
    Some(Str(raw)) if is_json_number_text(raw) => exclusive_maximum = Some(raw)
    Some(_) =>
      diags.error(
        "E-type",
        pointer_join(pointer, "exclusiveMaximum"),
        "exclusiveMaximum must be a boolean or number",
      )
  }
  {
    minimum,
    maximum,
    exclusive_minimum,
    exclusive_maximum,
    multiple_of: opt_num_text(obj, "multipleOf", pointer, diags),
    min_length: opt_non_neg_int(obj, "minLength", pointer, diags),
    max_length: opt_non_neg_int(obj, "maxLength", pointer, diags),
    pattern: opt_str(obj, "pattern", pointer, diags),
    min_items: opt_non_neg_int(obj, "minItems", pointer, diags),
    max_items: opt_non_neg_int(obj, "maxItems", pointer, diags),
    unique_items: opt_bool(obj, "uniqueItems", pointer, diags).unwrap_or(false),
    min_properties: opt_non_neg_int(obj, "minProperties", pointer, diags),
    max_properties: opt_non_neg_int(obj, "maxProperties", pointer, diags),
  }
}

///|
fn decode_schema_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> Schema? {
  let obj = match expect_object(node, pointer, "schema", diags) {
    Some(value) => value
    None => return None
  }
  let known : Array[String] = [
    "type", "format", "title", "description", "enum", "const", "items", "properties",
    "required", "additionalProperties", "allOf", "oneOf", "anyOf", "not", "nullable",
    "readOnly", "writeOnly", "minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum",
    "multipleOf", "minLength", "maxLength", "pattern", "minItems", "maxItems", "uniqueItems",
    "minProperties", "maxProperties", "discriminator", "default", "example", "examples",
    "deprecated",
  ]
  let (type_, types, type_has_null) = decode_schema_type(obj, pointer, diags)
  let format = opt_str(obj, "format", pointer, diags)
  let title = opt_str(obj, "title", pointer, diags)
  let description = opt_str(obj, "description", pointer, diags)
  let enum_ = match obj.get("enum") {
    Some(Array(values)) => Some(values.copy())
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, "enum"),
        "enum must be an array",
      )
      None
    }
    None => None
  }
  let const_ = obj.get("const")
  let items = match obj.get("items") {
    Some(items_node) =>
      decode_schema(items_node, pointer_join(pointer, "items"), diags)
    None => None
  }
  let properties : Array[(String, RefOr[Schema])] = []
  match obj.get("properties") {
    Some(Object(props)) => {
      let props_ptr = pointer_join(pointer, "properties")
      for entry in props.entries {
        let (key, prop) = entry
        let prop_pointer = pointer_join(props_ptr, key)
        match decode_schema(prop, prop_pointer, diags) {
          Some(decoded) => properties.push((key, decoded))
          None => ()
        }
      }
    }
    Some(_) =>
      diags.error(
        "E-type",
        pointer_join(pointer, "properties"),
        "properties must be an object",
      )
    None => ()
  }
  let required = opt_str_array(obj, "required", pointer, diags).unwrap_or([])
  let additional_properties : AdditionalProperties? = match
    obj.get("additionalProperties") {
    Some(Bool(b)) => Some(Allowed(b))
    Some(schema_node) =>
      match
        decode_schema(
          schema_node,
          pointer_join(pointer, "additionalProperties"),
          diags,
        ) {
        Some(decoded) => Some(AdditionalProperties::Schema(decoded))
        None => None
      }
    None => None
  }
  fn decode_schema_array(key : String) -> Array[RefOr[Schema]]? {
    let arr_ptr = pointer_join(pointer, key)
    match obj.get(key) {
      Some(Array(items)) => {
        let out : Array[RefOr[Schema]] = []
        for i, item in items {
          match decode_schema(item, arr_ptr + "/" + i.to_string(), diags) {
            Some(decoded) => out.push(decoded)
            None => ()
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

  let all_of = decode_schema_array("allOf")
  let one_of = decode_schema_array("oneOf")
  let any_of = decode_schema_array("anyOf")
  let not = match obj.get("not") {
    Some(not_node) =>
      decode_schema(not_node, pointer_join(pointer, "not"), diags)
    None => None
  }
  let nullable = opt_bool(obj, "nullable", pointer, diags).unwrap_or(false) ||
    type_has_null
  let read_only = opt_bool(obj, "readOnly", pointer, diags).unwrap_or(false)
  let write_only = opt_bool(obj, "writeOnly", pointer, diags).unwrap_or(false)
  let constraints = decode_constraints(obj, pointer, diags)
  let discriminator = decode_discriminator(obj, pointer, diags)
  let default = obj.get("default")
  let examples : Array[Node] = match obj.get("examples") {
    Some(Array(vals)) => vals.copy()
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, "examples"),
        "examples must be an array",
      )
      []
    }
    None => []
  }
  let example = match obj.get("example") {
    Some(ex) => Some(ex)
    None => if !examples.is_empty() { Some(examples[0]) } else { None }
  }
  let deprecated = opt_bool(obj, "deprecated", pointer, diags).unwrap_or(false)
  Some({
    type_,
    types,
    format,
    title,
    description,
    enum_,
    const_,
    items,
    properties,
    required,
    additional_properties,
    all_of,
    one_of,
    any_of,
    not,
    nullable,
    read_only,
    write_only,
    constraints,
    discriminator,
    default,
    example,
    examples,
    deprecated,
    extras: collect_extras(obj, known),
  })
}

///|
fn decode_discriminator(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> Discriminator? {
  let disc_ptr = pointer_join(pointer, "discriminator")
  match obj.get("discriminator") {
    Some(Object(disc)) => {
      let property_name = req_str(
        disc, "propertyName", disc_ptr, "discriminator", diags,
      )
      let mapping_ptr = pointer_join(disc_ptr, "mapping")
      let mapping : Array[(String, String)] = match disc.get("mapping") {
        Some(Object(mapping_obj)) => {
          let entries : Array[(String, String)] = []
          for entry in mapping_obj.entries {
            let (key, value) = entry
            match value {
              Str(ref_str) => entries.push((key, ref_str))
              _ =>
                diags.error(
                  "E-type",
                  pointer_join(mapping_ptr, key),
                  "mapping values must be strings",
                )
            }
          }
          entries
        }
        Some(_) => {
          diags.error("E-type", mapping_ptr, "mapping must be an object")
          []
        }
        None => []
      }
      match property_name {
        Some(name) =>
          Some({
            property_name: name,
            mapping,
            extras: collect_extras(disc, ["propertyName", "mapping"]),
          })
        None => None
      }
    }
    Some(_) => {
      diags.error("E-type", disc_ptr, "discriminator must be an object")
      None
    }
    None => None
  }
}
