// Generated test suite emitter (`gentests/`): schema `example` codec
// round-trips and MockTransport request/response tests for every operation
// (plan 6.4).

///|
fn is_plain_int_text(s : String) -> Bool {
  if s.is_empty() {
    return false
  }
  let mut start = 0
  if s.code_unit_at(0) == '-'.to_int().to_uint16() {
    if s.length() == 1 {
      return false
    }
    start = 1
  }
  for i in start..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    if cu < '0'.to_int() || cu > '9'.to_int() {
      return false
    }
  }
  true
}

///|
/// Serialize a string as an RFC 8259 JSON string literal (`\u00XX` for control
/// chars, never MoonBit `\u{XX}`).
fn json_string_lit(s : String) -> String {
  @cjson.Json::string(s).stringify()
}

///|
/// Serialize an OpenAPI `@spec.Node` directly to canonical JSON text.
fn spec_node_to_json_string(node : @spec.Node) -> String {
  match node {
    @spec.Null => "null"
    @spec.Bool(b) => if b { "true" } else { "false" }
    @spec.Number(raw) => raw
    @spec.Str(s) => json_string_lit(s)
    @spec.Array(items) => {
      let rendered = items.map(spec_node_to_json_string).join(",")
      "[\{rendered}]"
    }
    @spec.Object(obj) => {
      let pairs : Array[String] = []
      for entry in obj.entries {
        let (k, v) = entry
        pairs.push("\{json_string_lit(k)}:\{spec_node_to_json_string(v)}")
      }
      let joined = pairs.join(",")
      "{\{joined}}"
    }
  }
}

///|
/// Schema-aware JSON serialization of a YAML-parsed `@spec.Node` example.
/// `bobzhang/yaml` parses integers beyond `Int32::MAX` as `String`; when the
/// target schema field is numeric (`Int` / `Num`), restore pure integer strings
/// to JSON numbers so 64-bit YAML examples round-trip faithfully.
fn GenContext::spec_node_to_json_for_type(
  self : GenContext,
  node : @spec.Node,
  ft : @ir.FieldType,
  depth~ : Int32 = 0,
) -> String {
  if depth > 12 {
    return spec_node_to_json_string(node)
  }
  let resolved = self.resolve_alias(ft)
  match (node, resolved) {
    (@spec.Null, _) => "null"
    (@spec.Str(s), @ir.Prim(@ir.Int(_) | @ir.Num(_))) if is_plain_int_text(s) =>
      s
    (_, @ir.Optional(inner)) =>
      self.spec_node_to_json_for_type(node, inner, depth=depth + 1)
    (@spec.Array(items), @ir.List(inner)) => {
      let rendered = items
        .map(it => self.spec_node_to_json_for_type(it, inner, depth=depth + 1))
        .join(",")
      "[\{rendered}]"
    }
    (@spec.Object(obj), @ir.MapTo(inner)) => {
      let pairs : Array[String] = []
      for entry in obj.entries {
        let (k, v) = entry
        let v_json = self.spec_node_to_json_for_type(v, inner, depth=depth + 1)
        pairs.push("\{json_string_lit(k)}:\{v_json}")
      }
      let joined = pairs.join(",")
      "{\{joined}}"
    }
    (@spec.Object(obj), @ir.Named(ir_name)) =>
      match self.ir.def(ir_name) {
        Some(@ir.Record(r)) => {
          let field_map : Map[String, @ir.FieldType] = Map([])
          for f in r.fields {
            field_map[f.wire] = f.type_
          }
          let pairs : Array[String] = []
          for entry in obj.entries {
            let (k, v) = entry
            let v_json = match field_map.get(k) {
              Some(child_ft) =>
                self.spec_node_to_json_for_type(v, child_ft, depth=depth + 1)
              None => spec_node_to_json_string(v)
            }
            pairs.push("\{json_string_lit(k)}:\{v_json}")
          }
          let joined = pairs.join(",")
          "{\{joined}}"
        }
        Some(@ir.TaggedEnum(u)) => {
          let mut tag_val : String? = None
          for entry in obj.entries {
            if entry.0 == u.tag_property {
              tag_val = entry.1.as_str()
            }
          }
          match tag_val {
            Some(tv) => {
              for v in u.variants {
                if v.wire_tag == tv {
                  match v.payload {
                    @ir.Unit => return spec_node_to_json_string(node)
                    @ir.NewType(inner) =>
                      return self.spec_node_to_json_for_type(
                        node,
                        inner,
                        depth=depth + 1,
                      )
                    @ir.Fields(fs) => {
                      let field_map : Map[String, @ir.FieldType] = Map([])
                      for f in fs {
                        field_map[f.wire] = f.type_
                      }
                      let pairs : Array[String] = []
                      for entry in obj.entries {
                        let (k, val_n) = entry
                        let v_json = match field_map.get(k) {
                          Some(child_ft) =>
                            self.spec_node_to_json_for_type(
                              val_n,
                              child_ft,
                              depth=depth + 1,
                            )
                          None => spec_node_to_json_string(val_n)
                        }
                        pairs.push("\{json_string_lit(k)}:\{v_json}")
                      }
                      let joined = pairs.join(",")
                      return "{\{joined}}"
                    }
                  }
                }
              }
              spec_node_to_json_string(node)
            }
            None => spec_node_to_json_string(node)
          }
        }
        Some(@ir.ExternallyTaggedEnum(u)) =>
          match obj.entries {
            [(k, val_n)] => {
              for v in u.variants {
                if v.wire_tag == k {
                  match v.payload {
                    Some(inner) => {
                      let v_json = self.spec_node_to_json_for_type(
                        val_n,
                        inner,
                        depth=depth + 1,
                      )
                      return "{\{json_string_lit(k)}:\{v_json}}"
                    }
                    None => return spec_node_to_json_string(node)
                  }
                }
              }
              spec_node_to_json_string(node)
            }
            _ => spec_node_to_json_string(node)
          }
        Some(@ir.UntaggedEnum(u)) => {
          // Try object-compatible variants first to restore 64-bit YAML integers.
          for v in u.variants {
            let v_res = self.resolve_alias(v.type_)
            if v_res is @ir.Named(_) || v_res is @ir.MapTo(_) {
              return self.spec_node_to_json_for_type(
                node,
                v.type_,
                depth=depth + 1,
              )
            }
          }
          spec_node_to_json_string(node)
        }
        _ => spec_node_to_json_string(node)
      }
    (@spec.Str(s), @ir.Named(ir_name)) if is_plain_int_text(s) =>
      match self.ir.def(ir_name) {
        Some(@ir.UntaggedEnum(u)) => {
          for v in u.variants {
            if self.resolve_alias(v.type_) is @ir.Prim(@ir.Int(_) | @ir.Num(_)) {
              return s
            }
          }
          spec_node_to_json_string(node)
        }
        _ => spec_node_to_json_string(node)
      }
    _ => spec_node_to_json_string(node)
  }
}

///|
/// Emit a deterministic valid MoonBit value expression for `ft` (used to build
/// operation arguments in generated MockTransport tests).
fn GenContext::emit_sample_value(
  self : GenContext,
  ft : @ir.FieldType,
  visiting : Map[String, Bool],
  depth : Int32,
  expected_known~ : Bool = false,
) -> String? {
  if depth > 6 {
    return None
  }
  match ft {
    @ir.Prim(p) =>
      match prim_override(p, self.cfg) {
        Some("String") => Some("\"sample\"")
        Some("Int32") => Some("1")
        Some("Int64") => Some("1L")
        Some("UInt32") => Some("1U")
        Some("UInt64") => Some("1UL")
        Some("Int16") => Some("(1 : Int16)")
        Some("UInt16") => Some("(1 : UInt16)")
        Some("Byte") => Some("b'\\x01'")
        Some("Double") => Some("1.0")
        Some("Bool") => Some("true")
        Some("Char") => Some("'a'")
        Some("Bytes") => Some("b\"sample\"")
        Some("@uuid.UUID") =>
          Some("try! @uuid.from_hex(\"550e8400-e29b-41d4-a716-446655440000\")")
        Some("@rjson.DateTime") =>
          Some("try! @rjson.DateTime::from_rfc3339(\"2026-01-01T00:00:00Z\")")
        Some("@time.ZonedDateTime") =>
          Some("try! @rjson.rfc3339_parse(\"2026-01-01T00:00:00Z\")")
        Some(_) => None
        None =>
          match p {
            @ir.Str("uuid") =>
              Some(
                "try! @uuid.from_hex(\"550e8400-e29b-41d4-a716-446655440000\")",
              )
            @ir.Str("date-time") =>
              Some(
                "try! @rjson.DateTime::from_rfc3339(\"2026-01-01T00:00:00Z\")",
              )
            @ir.Str("binary" | "bytes") => Some("b\"sample\"")
            @ir.Str("char") => Some("'a'")
            @ir.Str(_) => Some("\"sample\"")
            @ir.Int("int64") => Some("1L")
            @ir.Int("uint64") => Some("1UL")
            @ir.Int("uint32") => Some("1U")
            @ir.Int("uint16") => Some("(1 : UInt16)")
            @ir.Int("uint8") => Some("b'\\x01'")
            @ir.Int("int16") => Some("(1 : Int16)")
            @ir.Int(_) => Some("1")
            @ir.Num(_) => Some("1.0")
            @ir.Bool => Some("true")
          }
      }
    @ir.List(_) => Some("[]")
    @ir.MapTo(_) => Some("Map([])")
    @ir.Optional(_) => Some("None")
    @ir.JsonValue => Some("@cjson.Json::object(Map([]))")
    @ir.Named(ir_name) => {
      if visiting.contains(ir_name) {
        return None
      }
      let def = match self.ir.def(ir_name) {
        Some(d) => d
        None => return None
      }
      let next_vis = visiting.copy()
      next_vis[ir_name] = true
      let tname = self.type_name(ir_name)
      let enum_prefix = if expected_known { "" } else { "@model.\{tname}::" }
      match def {
        @ir.Alias(a) =>
          self.emit_sample_value(a.target, next_vis, depth + 1, expected_known~)
        @ir.StringEnum(e) =>
          match e.variants {
            [first, ..] => Some("\{enum_prefix}\{first.name}")
            [] =>
              match e.unknown_variant {
                Some(unk) => Some("\{enum_prefix}\{unk}(\"sample\")")
                None => None
              }
          }
        @ir.Record(r) => {
          if r.fields.is_empty() {
            return Some("(@model.\{tname}::{})")
          }
          let inits : Array[String] = []
          for f in r.fields {
            match f.presence {
              @ir.Required =>
                match
                  self.emit_sample_value(
                    f.type_,
                    next_vis,
                    depth + 1,
                    expected_known=true,
                  ) {
                  Some(v) => inits.push("\{f.name}: \{v}")
                  None => return None
                }
              @ir.OptionalNullable if self.cfg.tri_state =>
                inits.push("\{f.name}: Absent")
              _ => inits.push("\{f.name}: None")
            }
          }
          let joined = inits.join(", ")
          if expected_known {
            Some("({ \{joined}, })")
          } else {
            Some("(@model.\{tname}::{ \{joined}, })")
          }
        }
        @ir.TaggedEnum(u) => {
          // Prefer Unit variants first, then Fields/NewType that terminate cleanly.
          for v in u.variants {
            if v.payload is @ir.Unit {
              return Some("\{enum_prefix}\{v.name}")
            }
          }
          for v in u.variants {
            match v.payload {
              @ir.Unit => return Some("\{enum_prefix}\{v.name}")
              @ir.NewType(inner) =>
                match
                  self.emit_sample_value(
                    inner,
                    next_vis,
                    depth + 1,
                    expected_known=true,
                  ) {
                  Some(expr) => return Some("\{enum_prefix}\{v.name}(\{expr})")
                  None => continue
                }
              @ir.Fields(fs) => {
                let args : Array[String] = []
                let mut ok = true
                for f in fs {
                  match f.presence {
                    @ir.Required =>
                      match
                        self.emit_sample_value(
                          f.type_,
                          next_vis,
                          depth + 1,
                          expected_known=true,
                        ) {
                        Some(v_expr) => args.push("\{f.name}=\{v_expr}")
                        None => {
                          ok = false
                          break
                        }
                      }
                    @ir.OptionalNullable if self.cfg.tri_state =>
                      args.push("\{f.name}=Absent")
                    _ => args.push("\{f.name}=None")
                  }
                }
                if ok {
                  let joined = args.join(", ")
                  return Some("\{enum_prefix}\{v.name}(\{joined})")
                }
              }
            }
          }
          match u.unknown_variant {
            Some(unk) =>
              Some("\{enum_prefix}\{unk}(@cjson.Json::object(Map([])))")
            None => None
          }
        }
        @ir.ExternallyTaggedEnum(u) => {
          // Prefer unit variants first, then payload variants that terminate cleanly.
          for v in u.variants {
            if v.payload is None {
              return Some("\{enum_prefix}\{v.name}")
            }
          }
          for v in u.variants {
            match v.payload {
              None => return Some("\{enum_prefix}\{v.name}")
              Some(inner) =>
                match
                  self.emit_sample_value(
                    inner,
                    next_vis,
                    depth + 1,
                    expected_known=true,
                  ) {
                  Some(expr) => return Some("\{enum_prefix}\{v.name}(\{expr})")
                  None => continue
                }
            }
          }
          match u.unknown_variant {
            Some(unk) =>
              Some("\{enum_prefix}\{unk}(@cjson.Json::object(Map([])))")
            None => None
          }
        }
        @ir.UntaggedEnum(u) => {
          for v in u.variants {
            match
              self.emit_sample_value(
                v.type_,
                next_vis,
                depth + 1,
                expected_known=true,
              ) {
              Some(expr) => return Some("\{enum_prefix}\{v.name}(\{expr})")
              None => continue
            }
          }
          None
        }
      }
    }
  }
}

///|
/// Emit a deterministic wire header string matching `ft` for MockTransport
/// responses carrying required response headers.
fn GenContext::emit_sample_header_value(
  self : GenContext,
  ft : @ir.FieldType,
) -> String {
  let resolved = self.resolve_alias(ft)
  match resolved {
    @ir.Prim(@ir.Str("uuid")) => "550e8400-e29b-41d4-a716-446655440000"
    @ir.Prim(@ir.Str("date-time")) => "2026-01-01T00:00:00Z"
    @ir.Prim(@ir.Str("binary" | "bytes")) => "c2FtcGxl"
    @ir.Prim(@ir.Str("char")) => "a"
    @ir.Prim(@ir.Int(_)) => "1"
    @ir.Prim(@ir.Num(_)) => "1.0"
    @ir.Prim(@ir.Bool) => "true"
    @ir.List(inner) => self.emit_sample_header_value(inner)
    @ir.Named(ir_name) =>
      match self.ir.def(ir_name) {
        Some(@ir.StringEnum(e)) =>
          match e.variants {
            [first, ..] => first.wire
            [] => "sample"
          }
        Some(@ir.ExternallyTaggedEnum(u)) => {
          for v in u.variants {
            if v.payload is None {
              return json_string_lit(v.wire_tag)
            }
          }
          "{}"
        }
        _ => "{}"
      }
    _ => "sample"
  }
}

///|
/// Emit a MoonBit expression producing `@cjson.Json` for a synthetic response
/// body matching `ft` (reusing `.to_json()` on generated sample values!).
fn GenContext::emit_sample_json_expr(
  self : GenContext,
  ft : @ir.FieldType,
) -> String? {
  match self.resolve_alias(ft) {
    @ir.List(_) => Some("@cjson.Json::array([])")
    @ir.MapTo(_) => Some("@cjson.Json::object(Map([]))")
    @ir.Optional(_) | @ir.JsonValue => Some("@cjson.Json::null()")
    _ =>
      match self.emit_sample_value(ft, Map([]), 0) {
        Some(val_expr) =>
          Some(self.emit_encode_expr(ft, val_expr, in_model=false))
        None => None
      }
  }
}

///|
fn status_code_sample(status : @spec.StatusCode) -> Int32 {
  match status {
    @spec.Code(c) => c
    @spec.Wildcard("2XX") => 200
    @spec.Wildcard("3XX") => 302
    _ => 200
  }
}

///|
/// Strip MoonBit comments (`// ...`), string literals (`"..."`, `#|...`), and
/// char literals (`'...'`) from generated test source so package-alias scans
/// never false-positive on OpenAPI schema `example` strings or license headers.
fn strip_mbt_strings_and_comments(src : String) -> String {
  let out = StringBuilder(capacity=src.length())
  // States: 0 = code, 1 = after '/', 2 = line comment, 3 = in string,
  // 4 = string escape, 5 = in char, 6 = char escape, 7 = after '#'
  let mut state : Int32 = 0
  for ch in src {
    match state {
      0 =>
        if ch == '/' {
          state = 1
        } else if ch == '"' {
          state = 3
        } else if ch == '\'' {
          state = 5
        } else if ch == '#' {
          state = 7
        } else {
          out.write_char(ch)
        }
      1 =>
        if ch == '/' {
          state = 2
        } else {
          out.write_char('/')
          if ch == '"' {
            state = 3
          } else if ch == '\'' {
            state = 5
          } else if ch == '#' {
            state = 7
          } else if ch == '/' {
            state = 1
          } else {
            out.write_char(ch)
            state = 0
          }
        }
      2 =>
        if ch == '\n' {
          out.write_char('\n')
          state = 0
        }
      3 => if ch == '\\' { state = 4 } else if ch == '"' { state = 0 }
      4 => state = 3
      5 => if ch == '\\' { state = 6 } else if ch == '\'' { state = 0 }
      6 => state = 5
      7 =>
        if ch == '|' {
          state = 2
        } else {
          out.write_char('#')
          if ch == '/' {
            state = 1
          } else if ch == '"' {
            state = 3
          } else if ch == '\'' {
            state = 5
          } else if ch == '#' {
            state = 7
          } else {
            out.write_char(ch)
            state = 0
          }
        }
      _ => state = 0
    }
  }
  if state == 1 {
    out.write_char('/')
  } else if state == 7 {
    out.write_char('#')
  }
  out.to_string()
}

///|
fn GenContext::emit_gentests_moon_pkg(
  self : GenContext,
  combined_test_src : String,
  uses_async : Bool,
) -> GeneratedFile raise @doc.CodegenError {
  let rt = runtime_base_path(self.cfg.runtime_package)
  let code_only = strip_mbt_strings_and_comments(combined_test_src)
  let has_deprecated = self.operations.iter().any(op => op.deprecated) ||
    self.ir
    .defs()
    .iter()
    .any(d => {
      match d {
        @ir.Record(r) => r.deprecated
        @ir.StringEnum(e) => e.deprecated
        @ir.TaggedEnum(u) => u.deprecated
        @ir.ExternallyTaggedEnum(u) => u.deprecated
        @ir.UntaggedEnum(u) => u.deprecated
        @ir.Alias(a) => a.deprecated
      }
    })
  let pkg = @project.MoonPkg::new()
  let pkg : @project.MoonPkg = {
    ..pkg,
    header: self.header_lines(),
    warnings: if has_deprecated {
      Some("-20")
    } else {
      None
    },
    supported_targets: if uses_async {
      Some("native+js+wasm")
    } else {
      None
    },
  }
  if code_only.contains("@client.") {
    pkg.test_imports.add(self.cfg.module_name, as_="client")
  }
  if code_only.contains("@model.") {
    pkg.test_imports.add("\{self.cfg.module_name}/model", as_="model")
  }
  if code_only.contains("@runtime.") {
    pkg.test_imports.add(rt, as_="runtime")
  }
  if code_only.contains("@rjson.") {
    pkg.test_imports.add("\{rt}/json", as_="rjson")
  }
  if code_only.contains("@testing.") {
    pkg.test_imports.add("\{rt}/testing", as_="testing")
  }
  if code_only.contains("@ws.") {
    pkg.test_imports.add("\{rt}/ws", as_="ws")
  }
  if code_only.contains("@cjson.") {
    pkg.test_imports.add("moonbitlang/core/json", as_="cjson")
  }
  if uses_async {
    pkg.test_imports.add("moonbitlang/core/async")
    pkg.allow_experimental.push("moonbitlang/core/async")
  }
  if code_only.contains("@uuid.") {
    pkg.test_imports.add("moonbitlang/x/uuid", as_="uuid")
  }
  { path: "gentests/moon.pkg", content: pkg.emit(sorted=true), }
}

///|
/// Emit `gentests/examples_test.mbt` round-tripping schema-level and
/// field-level `example` nodes through generated codecs.
fn GenContext::emit_examples_test_file(self : GenContext) -> GeneratedFile {
  let out = StringBuilder()
  for line in self.header_lines() {
    out.write_string("// \{line}\n")
  }
  out.write_string("\n")

  let mut schema_count : Int32 = 0
  let mut field_count : Int32 = 0
  let checks : Array[String] = []

  for def in self.ir.defs() {
    let tname = self.type_name(def.name())
    match def {
      @ir.Record(r) => {
        match r.example {
          Some(ex) if !(ex is @spec.Null) => {
            schema_count += 1
            let jlit = mbt_string_lit(
              self.spec_node_to_json_for_type(ex, @ir.Named(def.name())),
            )
            checks.push(
              "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __v : @model.\{tname} = @cjson.FromJson::from_json(__j, @rjson.JsonReader::root(__j).context())\n    let __re = __v.to_json()\n    let __v2 : @model.\{tname} = @cjson.FromJson::from_json(__re, @rjson.JsonReader::root(__re).context())\n    assert_eq(__v2.to_json(), __re)\n  }",
            )
          }
          _ => ()
        }
        for f in r.fields {
          match f.example {
            Some(ex) if !(ex is @spec.Null) => {
              field_count += 1
              let jlit = mbt_string_lit(
                self.spec_node_to_json_for_type(ex, f.type_),
              )
              let dec = self.emit_decode_expr(f.type_, "__r", in_model=false)
              let dec2 = self.emit_decode_expr(f.type_, "__r2", in_model=false)
              let enc = self.emit_encode_expr(f.type_, "__v", in_model=false)
              let enc2 = self.emit_encode_expr(f.type_, "__v2", in_model=false)
              checks.push(
                "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __r = @rjson.JsonReader::root(__j)\n    let __v = \{dec}\n    let __re = \{enc}\n    let __r2 = @rjson.JsonReader::root(__re)\n    let __v2 = \{dec2}\n    assert_eq(\{enc2}, __re)\n  }",
              )
            }
            _ => ()
          }
        }
      }
      @ir.TaggedEnum(u) =>
        match u.example {
          Some(ex) if !(ex is @spec.Null) => {
            schema_count += 1
            let jlit = mbt_string_lit(
              self.spec_node_to_json_for_type(ex, @ir.Named(def.name())),
            )
            checks.push(
              "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __v : @model.\{tname} = @cjson.FromJson::from_json(__j, @rjson.JsonReader::root(__j).context())\n    let __re = __v.to_json()\n    let __v2 : @model.\{tname} = @cjson.FromJson::from_json(__re, @rjson.JsonReader::root(__re).context())\n    assert_eq(__v2.to_json(), __re)\n  }",
            )
          }
          _ => ()
        }
      @ir.ExternallyTaggedEnum(u) =>
        match u.example {
          Some(ex) if !(ex is @spec.Null) => {
            schema_count += 1
            let jlit = mbt_string_lit(
              self.spec_node_to_json_for_type(ex, @ir.Named(def.name())),
            )
            checks.push(
              "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __v : @model.\{tname} = @cjson.FromJson::from_json(__j, @rjson.JsonReader::root(__j).context())\n    let __re = __v.to_json()\n    let __v2 : @model.\{tname} = @cjson.FromJson::from_json(__re, @rjson.JsonReader::root(__re).context())\n    assert_eq(__v2.to_json(), __re)\n  }",
            )
          }
          _ => ()
        }
      @ir.StringEnum(e) =>
        match e.example {
          Some(ex) if !(ex is @spec.Null) => {
            schema_count += 1
            let jlit = mbt_string_lit(
              self.spec_node_to_json_for_type(ex, @ir.Named(def.name())),
            )
            checks.push(
              "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __v : @model.\{tname} = @cjson.FromJson::from_json(__j, @rjson.JsonReader::root(__j).context())\n    let __re = __v.to_json()\n    let __v2 : @model.\{tname} = @cjson.FromJson::from_json(__re, @rjson.JsonReader::root(__re).context())\n    assert_eq(__v2.to_json(), __re)\n  }",
            )
          }
          _ => ()
        }
      @ir.UntaggedEnum(u) =>
        match u.example {
          Some(ex) if !(ex is @spec.Null) => {
            schema_count += 1
            let jlit = mbt_string_lit(
              self.spec_node_to_json_for_type(ex, @ir.Named(def.name())),
            )
            checks.push(
              "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __v : @model.\{tname} = @cjson.FromJson::from_json(__j, @rjson.JsonReader::root(__j).context())\n    let __re = __v.to_json()\n    let __v2 : @model.\{tname} = @cjson.FromJson::from_json(__re, @rjson.JsonReader::root(__re).context())\n    assert_eq(__v2.to_json(), __re)\n  }",
            )
          }
          _ => ()
        }
      @ir.Alias(a) =>
        match a.example {
          Some(ex) if !(ex is @spec.Null) => {
            schema_count += 1
            let jlit = mbt_string_lit(
              self.spec_node_to_json_for_type(ex, a.target),
            )
            let dec = self.emit_decode_expr(a.target, "__r", in_model=false)
            let dec2 = self.emit_decode_expr(a.target, "__r2", in_model=false)
            let enc = self.emit_encode_expr(a.target, "__v", in_model=false)
            let enc2 = self.emit_encode_expr(a.target, "__v2", in_model=false)
            checks.push(
              "  {\n    let __j = @rjson.parse_json(\{jlit})\n    let __r = @rjson.JsonReader::root(__j)\n    let __v = \{dec}\n    let __re = \{enc}\n    let __r2 = @rjson.JsonReader::root(__re)\n    let __v2 = \{dec2}\n    assert_eq(\{enc2}, __re)\n  }",
            )
          }
          _ => ()
        }
    }
  }

  out.write_string("///|\n")
  out.write_string(
    "test \"schema and field example codec round-trips (\{schema_count} schemas, \{field_count} fields)\" {\n",
  )
  if checks.is_empty() {
    out.write_string("  ()\n")
  } else {
    for c in checks {
      out.write_string(c)
      out.write_string("\n")
    }
  }
  out.write_string("}\n")
  { path: "gentests/examples_test.mbt", content: out.to_string(), }
}

///|
/// Emit `gentests/operations_test.mbt` exercising every generated operation
/// against `@testing.MockTransport` (and `@testing.MockWsDialer` for 101).
/// Returns `(file, has_async_tests)`.
fn GenContext::emit_operations_test_file(
  self : GenContext,
) -> (GeneratedFile, Bool) {
  let out = StringBuilder()
  for line in self.header_lines() {
    out.write_string("// \{line}\n")
  }
  out.write_string("\n")

  let client_name = self.cfg.client_name
  let mut has_async_tests = false

  for entry in self.groups {
    let (group_name, ops) = entry
    let label = if group_name == "" { "core" } else { group_name }
    let body_buf = StringBuilder()
    let mut emitted_ops : Int32 = 0
    for op in ops {
      let method_name = self.op_method_name(op)
      let is_ws = is_ws_operation(op)
      let param_namer = @name.Namer::new()
      param_namer.reserve("self")
      param_namer.reserve("__path")
      param_namer.reserve("__path_params")
      param_namer.reserve("__path_pre_encoded")
      param_namer.reserve("__qb")
      param_namer.reserve("__req")
      param_namer.reserve("__resp")
      param_namer.reserve("__sresp")
      param_namer.reserve("__hdrs")
      param_namer.reserve("__fb")
      param_namer.reserve("__mb")
      param_namer.reserve("__dialer")
      param_namer.reserve("__ws_url")
      param_namer.reserve("__protocols")
      if is_ws {
        param_namer.reserve("protocols")
      }
      let call_args : Array[String] = []
      let mut can_call = true
      let mut has_explicit_auth_header = false
      for p in op.params {
        let pname = param_namer.unique(p.name)
        if p.location is @spec.Header && p.wire.to_lower() == "authorization" {
          has_explicit_auth_header = true
        }
        if !p.presence.is_optional() {
          let sample_opt = match self.resolve_alias(p.type_) {
            @ir.List(inner) if p.location is @spec.Query =>
              match
                self.emit_sample_value(inner, Map([]), 0, expected_known=true) {
                Some(v) => Some("[\{v}]")
                None =>
                  self.emit_sample_value(
                    p.type_,
                    Map([]),
                    0,
                    expected_known=true,
                  )
              }
            _ =>
              self.emit_sample_value(p.type_, Map([]), 0, expected_known=true)
          }
          match sample_opt {
            Some(expr) => call_args.push("\{pname}=\{expr}")
            None => can_call = false
          }
        }
      }
      match op.body {
        @ir.Json(ft, required~, ..) => {
          let bname = param_namer.unique("body")
          if required {
            match self.emit_sample_value(ft, Map([]), 0, expected_known=true) {
              Some(expr) => call_args.push("\{bname}=\{expr}")
              None => can_call = false
            }
          }
        }
        @ir.Binary(required~, ..) => {
          let bname = param_namer.unique("body")
          if required {
            call_args.push("\{bname}=b\"sample\"")
          }
        }
        @ir.Text(required~, ..) => {
          let bname = param_namer.unique("body")
          if required {
            call_args.push("\{bname}=\"sample\"")
          }
        }
        @ir.Multipart(parts, required~, ..) =>
          for part in parts {
            let pname = param_namer.unique(part.name)
            if part.is_binary {
              ignore(param_namer.unique(pname + "_filename"))
            }
            if required && part.required {
              if part.is_binary {
                call_args.push("\{pname}=b\"sample\"")
              } else {
                match
                  self.emit_sample_value(
                    part.type_,
                    Map([]),
                    0,
                    expected_known=true,
                  ) {
                  Some(expr) => call_args.push("\{pname}=\{expr}")
                  None => can_call = false
                }
              }
            }
          }
        @ir.FormUrlEncoded(parts, required~, ..) =>
          for part in parts {
            let pname = param_namer.unique(part.name)
            if required && part.required {
              match
                self.emit_sample_value(
                  part.type_,
                  Map([]),
                  0,
                  expected_known=true,
                ) {
                Some(expr) => call_args.push("\{pname}=\{expr}")
                None => can_call = false
              }
            }
          }
        @ir.NoBody => ()
      }
      if !can_call {
        continue
      }
      let args_str = call_args.join(", ")
      if is_ws {
        emitted_ops += 1
        body_buf.write_string("  {\n")
        body_buf.write_string("    let prev_len = dialer.dial_count()\n")
        body_buf.write_string("    let _ = dialer.push_messages([])\n")
        body_buf.write_string(
          "    let _ = client.\{method_name}(\{args_str})\n",
        )
        body_buf.write_string(
          "    assert_eq(dialer.dial_count(), prev_len + 1)\n",
        )
        body_buf.write_string(
          "    assert_true(dialer.last_dial().unwrap().url.has_prefix(\"wss://api.example.test\"))\n",
        )
        body_buf.write_string("  }\n")
      } else {
        // Pick first success response (exact before wildcard) to mock
        let mut chosen : @ir.ResponseIR? = None
        for r in op.responses {
          if is_success_status(r.status) && r.status is @spec.Code(_) {
            chosen = Some(r)
            break
          }
        }
        if chosen is None {
          for r in op.responses {
            if is_success_status(r.status) {
              chosen = Some(r)
              break
            }
          }
        }
        if chosen is None {
          for r in op.responses {
            if r.status is @spec.Default {
              chosen = Some(r)
              break
            }
          }
        }
        let status_code : Int32 = match chosen {
          Some(r) => status_code_sample(r.status)
          None => 200
        }
        let hdr_pairs : Array[String] = []
        match chosen {
          Some(r) =>
            for h in r.headers {
              if h.required {
                let hval = self.emit_sample_header_value(h.type_)
                hdr_pairs.push(
                  "(\{mbt_string_lit(h.wire)}, \{mbt_string_lit(hval)})",
                )
              }
            }
          None => ()
        }
        let hdr_expr = if hdr_pairs.is_empty() {
          "@runtime.Headers::new()"
        } else {
          let joined = hdr_pairs.join(", ")
          "@runtime.Headers::of([\{joined}])"
        }
        let body_expr : String? = match chosen {
          Some(r) =>
            match r.body_kind {
              @ir.Empty => Some("b\"\"")
              @ir.Binary | @ir.Other(None) => Some("b\"sample\"")
              @ir.Text => Some("@runtime.utf8_encode(\"ok\")")
              @ir.Stream(@ir.Sse) =>
                Some("@runtime.utf8_encode(\"data: ok\\n\\n\")")
              @ir.Stream(@ir.Ndjson(ft)) =>
                match self.emit_sample_json_expr(ft) {
                  Some(jexpr) =>
                    Some(
                      "@runtime.utf8_encode((\{jexpr}).stringify() + \"\\n\")",
                    )
                  None => Some("@runtime.utf8_encode(\"{}\\n\")")
                }
              @ir.Stream(@ir.Binary) => Some("b\"sample\"")
              @ir.Json(ft) =>
                match self.emit_sample_json_expr(ft) {
                  Some(jexpr) =>
                    Some("@runtime.utf8_encode((\{jexpr}).stringify())")
                  None => None
                }
              @ir.Other(Some(ft)) => {
                let resolved = self.resolve_alias(ft)
                match resolved {
                  @ir.Prim(@ir.Str(fmt)) if (fmt == "binary" || fmt == "bytes") &&
                    self.cfg.format_override(fmt) is None => Some("b\"sample\"")
                  @ir.Prim(@ir.Str("")) => Some("@runtime.utf8_encode(\"ok\")")
                  _ =>
                    match self.emit_sample_json_expr(ft) {
                      Some(jexpr) =>
                        Some("@runtime.utf8_encode((\{jexpr}).stringify())")
                      None => None
                    }
                }
              }
            }
          None => Some("b\"\"")
        }
        match body_expr {
          Some(bexpr) => {
            emitted_ops += 1
            let method_lit = mbt_string_lit(op.http_method.to_wire())
            let expect_auth = if self.spec_declares_security {
              !op.security.is_empty()
            } else {
              true
            }
            body_buf.write_string("  {\n")
            body_buf.write_string(
              "    let _ = mock.push_response(@runtime.Response::new(status=\{status_code}, headers=\{hdr_expr}, body=\{bexpr}))\n",
            )
            body_buf.write_string(
              "    let _ = client.\{method_name}(\{args_str})\n",
            )
            body_buf.write_string(
              "    let req = mock.last_request().unwrap()\n",
            )
            body_buf.write_string(
              "    assert_eq(req.http_method(), \{method_lit})\n",
            )
            body_buf.write_string(
              "    assert_true(req.url().has_prefix(\"https://api.example.test\"))\n",
            )
            if !has_explicit_auth_header {
              if expect_auth {
                body_buf.write_string(
                  "    assert_eq(req.headers().get(\"Authorization\"), Some(\"Bearer test-token\"))\n",
                )
              } else {
                body_buf.write_string(
                  "    assert_eq(req.headers().get(\"Authorization\"), None)\n",
                )
              }
            }
            body_buf.write_string("  }\n")
          }
          None => ()
        }
      }
    }
    if emitted_ops == 0 {
      continue
    }
    has_async_tests = true
    let count_suffix = if emitted_ops == ops.length() {
      "\{emitted_ops} ops"
    } else {
      "\{emitted_ops}/\{ops.length()} ops"
    }
    out.write_string("///|\n")
    out.write_string(
      "async test \"generated operations: \{label} (\{count_suffix})\" {\n",
    )
    out.write_string("  let mock = @testing.MockTransport::new()\n")
    if self.client_uses_ws {
      out.write_string("  let dialer = @testing.MockWsDialer::new()\n")
      out.write_string(
        "  let client = @client.\{client_name}::new(mock, base_url=\"https://api.example.test\", auth=Bearer(\"test-token\"), ws_dialer=dialer as &@ws.WebSocketDialer)\n",
      )
    } else {
      out.write_string(
        "  let client = @client.\{client_name}::new(mock, base_url=\"https://api.example.test\", auth=Bearer(\"test-token\"))\n",
      )
    }
    out.write_string(body_buf.to_string())
    out.write_string("}\n\n")
  }

  (
    { path: "gentests/operations_test.mbt", content: out.to_string(), },
    has_async_tests,
  )
}

///|
fn GenContext::emit_test_files(
  self : GenContext,
) -> (Array[GeneratedFile], Bool) raise @doc.CodegenError {
  if !self.cfg.emit_tests {
    return ([], false)
  }
  let ex_file = self.emit_examples_test_file()
  let (ops_file, has_async_tests) = self.emit_operations_test_file()
  let pkg_file = self.emit_gentests_moon_pkg(
    ex_file.content + "\n" + ops_file.content,
    has_async_tests,
  )
  ([pkg_file, ex_file, ops_file], has_async_tests)
}
