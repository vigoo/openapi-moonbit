// Deterministic text serialization of the IR — the snapshot format used for
// done-when verification and golden diffs.

///|
/// Render a field type compactly.
pub fn field_type_to_text(field_type : FieldType) -> String {
  match field_type {
    Prim(Str("")) => "String"
    Prim(Str("uuid")) => "Uuid"
    Prim(Str("date-time")) => "DateTime"
    Prim(Str("char")) => "Char"
    Prim(Str(format)) => "String(\{format})"
    Prim(Int("")) => "Int32"
    Prim(Int(format)) => "Int(\{format})"
    Prim(Num("")) => "Double"
    Prim(Num(format)) => "Num(\{format})"
    Prim(Bool) => "Bool"
    Named(name) => name
    List(inner) => "[\{field_type_to_text(inner)}]"
    MapTo(inner) => "{\{field_type_to_text(inner)}}"
    Optional(inner) => "\{field_type_to_text(inner)}?"
    JsonValue => "Json"
  }
}

///|
fn presence_mark(presence : Presence) -> String {
  match presence {
    Required => "!"
    RequiredNullable => "!?"
    Optional => ""
    OptionalNullable => "?"
  }
}

///|
fn field_to_text(field : FieldIR) -> String {
  "\{field.name}: \{field_type_to_text(field.type_)}\{presence_mark(field.presence)}"
}

///|
/// One-line rendering of a definition.
pub fn type_def_to_text(def : TypeDef) -> String {
  match def {
    Record(data) => {
      let parts : Array[String] = []
      for field in data.fields {
        parts.push(field_to_text(field))
      }
      "record \{data.name} {\{parts.join(" ")}}"
    }
    TaggedEnum(data) => {
      let parts : Array[String] = []
      for variant in data.variants {
        parts.push(variant_to_text(variant))
      }
      let open_mark = match data.unknown_variant {
        Some(u) => " ..(\{u})"
        None => ""
      }
      "tagged \{data.name}[\{data.tag_property}] {\{parts.join(" | ")}\{open_mark}}"
    }
    ExternallyTaggedEnum(data) => {
      let parts : Array[String] = []
      for v in data.variants {
        let head = if v.name == v.wire_tag {
          v.name
        } else {
          "\{v.name}[\"\{v.wire_tag}\"]"
        }
        match v.payload {
          None => parts.push(head)
          Some(ft) => parts.push("\{head}(\{field_type_to_text(ft)})")
        }
      }
      let open_mark = match data.unknown_variant {
        Some(u) => " ..(\{u})"
        None => ""
      }
      "external_tagged \{data.name} {\{parts.join(" | ")}\{open_mark}}"
    }
    StringEnum(data) => {
      let parts : Array[String] = []
      for v in data.variants {
        if v.name == v.wire {
          parts.push(v.name)
        } else {
          parts.push("\{v.name}=\"\{v.wire}\"")
        }
      }
      let open_mark = match data.unknown_variant {
        Some(u) => " ..(\{u})"
        None => ""
      }
      "enum \{data.name} {\{parts.join(" | ")}\{open_mark}}"
    }
    UntaggedEnum(data) => {
      let parts : Array[String] = []
      for v in data.variants {
        parts.push("\{v.name}(\{field_type_to_text(v.type_)})")
      }
      "untagged \{data.name} {\{parts.join(" | ")}}"
    }
    Alias(data) => "alias \{data.name} = \{field_type_to_text(data.target)}"
  }
}

///|
fn variant_to_text(variant : VariantIR) -> String {
  let head = if variant.name == variant.wire_tag {
    variant.name
  } else {
    "\{variant.name}[\"\{variant.wire_tag}\"]"
  }
  match variant.payload {
    Unit => head
    NewType(field_type) => "\{head}(\{field_type_to_text(field_type)})"
    Fields(fields) => {
      let parts : Array[String] = []
      for field in fields {
        parts.push(field_to_text(field))
      }
      "\{head}(\{parts.join(", ")})"
    }
  }
}

///|
/// Compact operation line.
pub fn op_to_text(op : OpIR) -> String {
  let out = StringBuilder()
  out.write_string(
    "\{op.http_method.to_wire()} \{op.path} [\{op.group}] \{op.method_name}",
  )
  if op.deprecated {
    out.write_string(" DEPRECATED")
  }
  for param in op.params {
    out.write_string(" ")
    out.write_string(param.location_text())
    out.write_string(" ")
    out.write_string(
      "\{param.name}: \{field_type_to_text(param.type_)}\{presence_mark(param.presence)}",
    )
  }
  match op.body {
    Json(ft, required~, ..) => {
      out.write_string(" body:")
      out.write_string(field_type_to_text(ft))
      if required {
        out.write_string("!")
      }
    }
    Multipart(parts, required~, ..) => {
      out.write_string(" multipart[")
      let names : Array[String] = []
      for part in parts {
        let req_mark = if part.required { "!" } else { "" }
        names.push("\{part.wire}:\{field_type_to_text(part.type_)}\{req_mark}")
      }
      out.write_string(names.join(","))
      out.write_string("]")
      if required {
        out.write_string("!")
      }
    }
    FormUrlEncoded(parts, required~, ..) => {
      out.write_string(" form[")
      let names : Array[String] = []
      for part in parts {
        let req_mark = if part.required { "!" } else { "" }
        names.push("\{part.wire}:\{field_type_to_text(part.type_)}\{req_mark}")
      }
      out.write_string(names.join(","))
      out.write_string("]")
      if required {
        out.write_string("!")
      }
    }
    Text(content_type~, required~, ..) => {
      out.write_string(" text(\{content_type})")
      if required {
        out.write_string("!")
      }
    }
    Binary(required~, ..) => {
      out.write_string(" body:Binary")
      if required {
        out.write_string("!")
      }
    }
    NoBody => ()
  }
  for response in op.responses {
    out.write_string(" ")
    out.write_string(response.status_text())
    out.write_string(":")
    match response.body_kind {
      Empty => out.write_string("-")
      Json(ft) => out.write_string(field_type_to_text(ft))
      Binary => out.write_string("Binary")
      Text => out.write_string("Text")
      Stream(Sse) => out.write_string("Stream<SSE>")
      Stream(Ndjson(ft)) =>
        out.write_string("Stream<NDJSON:\{field_type_to_text(ft)}>")
      Stream(Binary) => out.write_string("Stream<Binary>")
      Other(Some(ft)) => out.write_string(field_type_to_text(ft))
      Other(None) => out.write_string("Raw")
    }
    for header in response.headers {
      out.write_string(" H\{header.wire}")
    }
  }
  if !op.security.is_empty() {
    let alts : Array[String] = []
    for alt in op.security {
      if alt.schemes.is_empty() {
        alts.push("{}")
      } else {
        let names = alt.schemes.map(fn(s) { s.scheme })
        alts.push(names.join("+"))
      }
    }
    out.write_string(" auth[\{alts.join("|")}]")
  }
  out.to_string()
}

///|
fn ParamIR::location_text(self : ParamIR) -> String {
  match self.location {
    Path => "path"
    Query => "query"
    Header => "header"
    Cookie => "cookie"
  }
}

///|
fn ResponseIR::status_text(self : ResponseIR) -> String {
  match self.status {
    @spec.Code(value) => value.to_string()
    @spec.Wildcard(text) => text
    @spec.Default => "default"
  }
}

///|
/// Full deterministic summary: counts, types in discovery order, operations in
/// document order, groups, and component accounting.
pub fn IrModel::summary(self : IrModel) -> String {
  let out = StringBuilder()
  out.write_string("== counts\n")
  out.write_string("types: \{self.defs().length()}\n")
  out.write_string("operations: \{self.operations().length()}\n")
  out.write_string("components: \{self.accounting().length()}\n")
  out.write_string("groups: \{self.groups().length()}\n")
  out.write_string("== types\n")
  for def in self.defs() {
    out.write_string(type_def_to_text(def))
    out.write_char('\n')
  }
  out.write_string("== operations\n")
  for op in self.operations() {
    out.write_string(op_to_text(op))
    out.write_char('\n')
  }
  out.write_string("== groups\n")
  for pair in self.groups() {
    let (group, ids) = pair
    out.write_string("\{group}: \{ids.length()}\n")
  }
  out.write_string("== components\n")
  for pair in self.accounting() {
    let (component, note) = pair
    out.write_string("\{component} => \{note}\n")
  }
  out.to_string()
}
