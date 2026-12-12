// OpenAPI IR -> MoonBit `TypeExpr`, JSON codec expressions, and parameter
// scalar/wire formatting expressions.

///|
/// Escape a MoonBit double-quoted string literal (`"..."`).
/// Control characters (`< 0x20` and `0x7F`) are emitted as hexadecimal `\u{...}`.
fn mbt_string_lit(s : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for ch in s {
    match ch {
      '\\' => out.write_string("\\\\")
      '"' => out.write_string("\\\"")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => {
        let code = ch.to_int()
        if code < 0x20 || code == 0x7F {
          out.write_string("\\u{")
          out.write_string(code.to_string(radix=16))
          out.write_char('}')
        } else {
          out.write_char(ch)
        }
      }
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
/// Render a `@doc.TypeExpr` as MoonBit source syntax (for inline annotations
/// inside generated function bodies).
fn render_type_expr(ty : @doc.TypeExpr) -> String {
  match ty {
    @doc.Name(name) => name
    @doc.Qualified(pkg~, name~) => "@\{pkg}.\{name}"
    @doc.Applied(base~, args~) => {
      let rendered = args.map(render_type_expr).join(", ")
      "\{render_type_expr(base)}[\{rendered}]"
    }
    @doc.Option(inner) => "\{render_type_expr(inner)}?"
    @doc.Tuple(items) => {
      let rendered = items.map(render_type_expr).join(", ")
      "(\{rendered})"
    }
    @doc.Arrow(args~, ret~, error~, is_async~) => {
      let prefix = if is_async { "async " } else { "" }
      let rendered_args = args.map(render_type_expr).join(", ")
      let err_suffix = match error {
        @doc.NoRaise => ""
        @doc.DefaultRaise => " raise"
        @doc.TypedRaise(et) => " raise \{render_type_expr(et)}"
        @doc.ExplicitNoraise => " noraise"
      }
      "\{prefix}(\{rendered_args}) -> \{render_type_expr(ret)}\{err_suffix}"
    }
    @doc.Object(inner) => "&\{render_type_expr(inner)}"
    @doc.Raw(s) => s
  }
}

///|
fn GenContext::prim_type_expr(
  self : GenContext,
  prim : @ir.Prim,
) -> @doc.TypeExpr {
  match prim_override(prim, self.cfg) {
    Some(custom) => @doc.Raw(custom)
    None =>
      match prim {
        @ir.Str(fmt) =>
          match fmt {
            "uuid" => @doc.TypeExpr::qualified("uuid", "UUID")
            "date-time" => @doc.TypeExpr::qualified("rjson", "DateTime")
            "binary" | "bytes" => @doc.Name("Bytes")
            "char" => @doc.Name("Char")
            _ => @doc.Name("String")
          }
        @ir.Int(fmt) =>
          match fmt {
            "int64" => @doc.Name("Int64")
            "uint64" => @doc.Name("UInt64")
            "uint32" => @doc.Name("UInt32")
            "uint16" => @doc.Name("UInt16")
            "uint8" => @doc.Name("Byte")
            "int16" => @doc.Name("Int16")
            _ => @doc.Name("Int32")
          }
        @ir.Num(_) => @doc.Name("Double")
        @ir.Bool => @doc.Name("Bool")
      }
  }
}

///|
/// Convert an IR `FieldType` to a `@doc.TypeExpr`.
/// `in_model=true` emits unqualified model type names (`Foo`);
/// `in_model=false` qualifies model types as `@model.Foo`.
fn GenContext::field_type_expr(
  self : GenContext,
  ft : @ir.FieldType,
  in_model~ : Bool,
) -> @doc.TypeExpr {
  match ft {
    @ir.Prim(p) => self.prim_type_expr(p)
    @ir.Named(ir_name) => {
      let resolved = self.type_name(ir_name)
      if in_model {
        @doc.Name(resolved)
      } else {
        @doc.TypeExpr::qualified("model", resolved)
      }
    }
    @ir.List(inner) => self.field_type_expr(inner, in_model~).array()
    @ir.MapTo(inner) => self.field_type_expr(inner, in_model~).map()
    @ir.Optional(inner) => self.field_type_expr(inner, in_model~).optional()
    @ir.JsonValue => @doc.TypeExpr::qualified("cjson", "Json")
  }
}

///|
/// Convert a `FieldIR` (combining `type_` and `presence`) to its struct field type.
fn GenContext::struct_field_type(
  self : GenContext,
  field : @ir.FieldIR,
  in_model~ : Bool,
) -> @doc.TypeExpr {
  let base = self.field_type_expr(field.type_, in_model~)
  match field.presence {
    @ir.Required => base
    @ir.OptionalNullable if self.cfg.tri_state => {
      let wrapper = if in_model {
        @doc.Name("NullableField")
      } else {
        @doc.TypeExpr::qualified("model", "NullableField")
      }
      @doc.Applied(base=wrapper, args=[base])
    }
    @ir.Optional | @ir.RequiredNullable | @ir.OptionalNullable =>
      base.optional()
  }
}

///|
fn emit_override_decode(target : String, reader_expr : String) -> String {
  match target {
    "String" => "\{reader_expr}.read_string()"
    "Int32" => "\{reader_expr}.read_int32()"
    "Int64" => "\{reader_expr}.read_int64()"
    "UInt32" => "\{reader_expr}.read_uint32()"
    "UInt64" => "\{reader_expr}.read_uint64()"
    "Int16" => "\{reader_expr}.read_int16()"
    "UInt16" => "\{reader_expr}.read_uint16()"
    "Byte" => "\{reader_expr}.read_byte()"
    "Double" => "\{reader_expr}.read_double()"
    "Bool" => "\{reader_expr}.read_bool()"
    "Char" => "\{reader_expr}.read_char()"
    "Bytes" => "\{reader_expr}.read_base64()"
    "@uuid.UUID" =>
      "(try @uuid.from_hex(\{reader_expr}.read_string()) catch { _ => { let __err = \{reader_expr}.error(\"invalid uuid\"); raise __err } })"
    "@rjson.DateTime" => "@rjson.DateTime::new(\{reader_expr}.read_datetime())"
    "@time.ZonedDateTime" => "\{reader_expr}.read_datetime()"
    _ =>
      "((@cjson.FromJson::from_json(\{reader_expr}.raw(), \{reader_expr}.context())) : \{target})"
  }
}

///|
fn emit_override_encode(target : String, val_expr : String) -> String {
  match target {
    "String" => "@rjson.write_string(\{val_expr})"
    "Int32" => "@rjson.write_int32(\{val_expr})"
    "Int64" => "@rjson.write_int64(\{val_expr})"
    "UInt32" => "@rjson.write_uint32(\{val_expr})"
    "UInt64" => "@rjson.write_uint64(\{val_expr})"
    "Int16" => "@rjson.write_int16(\{val_expr})"
    "UInt16" => "@rjson.write_uint16(\{val_expr})"
    "Byte" => "@rjson.write_byte(\{val_expr})"
    "Double" => "@rjson.write_double(\{val_expr})"
    "Bool" => "@rjson.write_bool(\{val_expr})"
    "Char" => "@rjson.write_char(\{val_expr})"
    "Bytes" => "@rjson.write_base64(\{val_expr})"
    "@uuid.UUID" => "@rjson.write_string((\{val_expr}).to_string())"
    "@rjson.DateTime" => "@rjson.write_datetime((\{val_expr}).inner())"
    "@time.ZonedDateTime" => "@rjson.write_datetime(\{val_expr})"
    _ => "(\{val_expr}).to_json()"
  }
}

///|
fn emit_override_scalar_to_string(target : String, val_expr : String) -> String {
  match target {
    "String" => val_expr
    "Int32" => "@encoding.format_int32(\{val_expr})"
    "Int64" => "@encoding.format_int64(\{val_expr})"
    "UInt32" => "@encoding.format_uint32(\{val_expr})"
    "UInt64" => "@encoding.format_uint64(\{val_expr})"
    "Int16" => "@encoding.format_int16(\{val_expr})"
    "UInt16" => "@encoding.format_uint16(\{val_expr})"
    "Byte" => "@encoding.format_byte(\{val_expr})"
    "Double" => "@encoding.format_double(\{val_expr})"
    "Bool" => "@encoding.format_bool(\{val_expr})"
    "Char" => "@encoding.format_char(\{val_expr})"
    "Bytes" => "@rjson.base64_encode(\{val_expr})"
    "@uuid.UUID" => "(\{val_expr}).to_string()"
    "@rjson.DateTime" => "(\{val_expr}).to_rfc3339()"
    "@time.ZonedDateTime" => "@encoding.format_datetime(\{val_expr})"
    _ => "(\{val_expr}).to_string()"
  }
}

///|
fn emit_parse_char_header(raw_expr : String, err_name : String) -> String {
  "({ let __chars = (\{raw_expr}).to_array(); if __chars.length() == 1 { __chars[0] } else { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid char header\", body=\{raw_expr}); raise __err } })"
}

///|
fn emit_parse_bool_header(raw_expr : String, err_name : String) -> String {
  "(match \{raw_expr} { \"true\" => true; \"false\" => false; _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid boolean header\", body=\{raw_expr}); raise __err } })"
}

///|
fn emit_parse_double_header(raw_expr : String, err_name : String) -> String {
  "(try { let __hj = @rjson.parse_json(\{raw_expr}); @rjson.JsonReader::root(__hj).read_double() } catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
}

///|
fn emit_override_parse_header(
  target : String,
  raw_expr : String,
  err_name : String,
) -> String {
  match target {
    "String" => raw_expr
    "Int32" =>
      "(match @rjson.parse_int64_text(\{raw_expr}) { Some(v) if v >= -2147483648L && v <= 2147483647L => v.to_int(); _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid int32 header\", body=\{raw_expr}); raise __err } })"
    "Int64" =>
      "(match @rjson.parse_int64_text(\{raw_expr}) { Some(v) => v; None => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid int64 header\", body=\{raw_expr}); raise __err } })"
    "UInt64" =>
      "(match @rjson.parse_uint64_text(\{raw_expr}) { Some(v) => v; None => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid uint64 header\", body=\{raw_expr}); raise __err } })"
    "UInt32" =>
      "(match @rjson.parse_uint64_text(\{raw_expr}) { Some(v) if v <= 4294967295UL => v.to_uint(); _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid uint32 header\", body=\{raw_expr}); raise __err } })"
    "UInt16" =>
      "(match @rjson.parse_uint64_text(\{raw_expr}) { Some(v) if v <= 65535UL => v.to_int().to_uint16(); _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid uint16 header\", body=\{raw_expr}); raise __err } })"
    "Byte" =>
      "(match @rjson.parse_uint64_text(\{raw_expr}) { Some(v) if v <= 255UL => v.to_int().to_byte(); _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid byte header\", body=\{raw_expr}); raise __err } })"
    "Int16" =>
      "(match @rjson.parse_int64_text(\{raw_expr}) { Some(v) if v >= -32768L && v <= 32767L => Int16::from_int64(v); _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid int16 header\", body=\{raw_expr}); raise __err } })"
    "Double" => emit_parse_double_header(raw_expr, err_name)
    "Bool" => emit_parse_bool_header(raw_expr, err_name)
    "Char" => emit_parse_char_header(raw_expr, err_name)
    "Bytes" =>
      "(try @rjson.base64_decode(\{raw_expr}) catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
    "@uuid.UUID" =>
      "(try @uuid.from_hex(\{raw_expr}) catch { _ => { let __err = \{err_name}::Decode(status=__resp.status(), message=\"invalid uuid header\", body=\{raw_expr}); raise __err } })"
    "@rjson.DateTime" =>
      "(try @rjson.DateTime::from_rfc3339(\{raw_expr}) catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
    "@time.ZonedDateTime" =>
      "(try @rjson.rfc3339_parse(\{raw_expr}) catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
    _ =>
      "(try ((@cjson.FromJson::from_json(@cjson.Json::string(\{raw_expr}), @rjson.JsonReader::root(@cjson.Json::null()).context())) : \{target}) catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
  }
}

///|
/// Emit a MoonBit expression decoding a `FieldType` from a `JsonReader`
/// variable `reader_expr` (which raises `@cjson.JsonDecodeError`).
fn GenContext::emit_decode_expr(
  self : GenContext,
  ft : @ir.FieldType,
  reader_expr : String,
  in_model~ : Bool,
  depth~ : Int32 = 0,
) -> String {
  let resolved = self.resolve_alias(ft)
  match resolved {
    @ir.Prim(p) =>
      match prim_override(p, self.cfg) {
        Some(target) => emit_override_decode(target, reader_expr)
        None =>
          match p {
            @ir.Str(fmt) =>
              match fmt {
                "uuid" => emit_override_decode("@uuid.UUID", reader_expr)
                "date-time" =>
                  emit_override_decode("@rjson.DateTime", reader_expr)
                "binary" | "bytes" => emit_override_decode("Bytes", reader_expr)
                "char" => emit_override_decode("Char", reader_expr)
                _ => emit_override_decode("String", reader_expr)
              }
            @ir.Int(fmt) =>
              match fmt {
                "int64" => emit_override_decode("Int64", reader_expr)
                "uint64" => emit_override_decode("UInt64", reader_expr)
                "uint32" => emit_override_decode("UInt32", reader_expr)
                "uint16" => emit_override_decode("UInt16", reader_expr)
                "uint8" => emit_override_decode("Byte", reader_expr)
                "int16" => emit_override_decode("Int16", reader_expr)
                _ => emit_override_decode("Int32", reader_expr)
              }
            @ir.Num(_) => emit_override_decode("Double", reader_expr)
            @ir.Bool => emit_override_decode("Bool", reader_expr)
          }
      }
    @ir.Named(ir_name) => {
      let ty_str = render_type_expr(
        self.field_type_expr(@ir.Named(ir_name), in_model~),
      )
      "((@cjson.FromJson::from_json(\{reader_expr}.raw(), \{reader_expr}.context())) : \{ty_str})"
    }
    @ir.List(inner) => {
      let v = "__el_\{depth}"
      let inner_dec = self.emit_decode_expr(
        inner,
        v,
        in_model~,
        depth=depth + 1,
      )
      "\{reader_expr}.read_array().map(\{v} => \{inner_dec})"
    }
    @ir.MapTo(inner) => {
      let v = "__mv_\{depth}"
      let inner_dec = self.emit_decode_expr(
        inner,
        v,
        in_model~,
        depth=depth + 1,
      )
      "\{reader_expr}.read_map(\{v} => \{inner_dec})"
    }
    @ir.Optional(inner) => {
      let inner_dec = self.emit_decode_expr(
        inner,
        reader_expr,
        in_model~,
        depth=depth + 1,
      )
      let opt_ty = render_type_expr(
        self.field_type_expr(@ir.Optional(inner), in_model~),
      )
      "(if \{reader_expr}.is_null() { (None : \{opt_ty}) } else { Some(\{inner_dec}) })"
    }
    @ir.JsonValue => "\{reader_expr}.raw()"
  }
}

///|
/// Emit a MoonBit expression encoding a value `val_expr` of `FieldType` into
/// `@cjson.Json`.
fn GenContext::emit_encode_expr(
  self : GenContext,
  ft : @ir.FieldType,
  val_expr : String,
  in_model~ : Bool,
  depth~ : Int32 = 0,
) -> String {
  let resolved = self.resolve_alias(ft)
  match resolved {
    @ir.Prim(p) =>
      match prim_override(p, self.cfg) {
        Some(target) => emit_override_encode(target, val_expr)
        None =>
          match p {
            @ir.Str(fmt) =>
              match fmt {
                "uuid" => emit_override_encode("@uuid.UUID", val_expr)
                "date-time" => emit_override_encode("@rjson.DateTime", val_expr)
                "binary" | "bytes" => emit_override_encode("Bytes", val_expr)
                "char" => emit_override_encode("Char", val_expr)
                _ => emit_override_encode("String", val_expr)
              }
            @ir.Int(fmt) =>
              match fmt {
                "int64" => emit_override_encode("Int64", val_expr)
                "uint64" => emit_override_encode("UInt64", val_expr)
                "uint32" => emit_override_encode("UInt32", val_expr)
                "uint16" => emit_override_encode("UInt16", val_expr)
                "uint8" => emit_override_encode("Byte", val_expr)
                "int16" => emit_override_encode("Int16", val_expr)
                _ => emit_override_encode("Int32", val_expr)
              }
            @ir.Num(_) => emit_override_encode("Double", val_expr)
            @ir.Bool => emit_override_encode("Bool", val_expr)
          }
      }
    @ir.Named(_) => "(\{val_expr}).to_json()"
    @ir.List(inner) => {
      let v = "__ev_\{depth}"
      let inner_enc = self.emit_encode_expr(
        inner,
        v,
        in_model~,
        depth=depth + 1,
      )
      "@cjson.Json::array((\{val_expr}).map(\{v} => \{inner_enc}))"
    }
    @ir.MapTo(inner) => {
      let k = "__mk_\{depth}"
      let v = "__mv_\{depth}"
      let m = "__mm_\{depth}"
      let inner_enc = self.emit_encode_expr(
        inner,
        v,
        in_model~,
        depth=depth + 1,
      )
      "{ let \{m} : Map[String, @cjson.Json] = Map([]); for \{k}, \{v} in \{val_expr} { \{m}[\{k}] = \{inner_enc} }; @cjson.Json::object(\{m}) }"
    }
    @ir.Optional(inner) => {
      let v = "__ov_\{depth}"
      let inner_enc = self.emit_encode_expr(
        inner,
        v,
        in_model~,
        depth=depth + 1,
      )
      "(match \{val_expr} { Some(\{v}) => \{inner_enc}; None => @cjson.Json::null() })"
    }
    @ir.JsonValue => val_expr
  }
}

///|
/// Emit an expression converting a scalar/enum/UUID/DateTime parameter value
/// into a wire `String` (for path, query, header, cookie parameters).
fn GenContext::emit_scalar_to_string(
  self : GenContext,
  ft : @ir.FieldType,
  val_expr : String,
) -> String {
  let resolved = self.resolve_alias(ft)
  match resolved {
    @ir.Prim(p) =>
      match prim_override(p, self.cfg) {
        Some(target) => emit_override_scalar_to_string(target, val_expr)
        None =>
          match p {
            @ir.Str(fmt) =>
              match fmt {
                "uuid" => emit_override_scalar_to_string("@uuid.UUID", val_expr)
                "date-time" =>
                  emit_override_scalar_to_string("@rjson.DateTime", val_expr)
                "binary" | "bytes" =>
                  emit_override_scalar_to_string("Bytes", val_expr)
                "char" => emit_override_scalar_to_string("Char", val_expr)
                _ => emit_override_scalar_to_string("String", val_expr)
              }
            @ir.Int(fmt) =>
              match fmt {
                "int64" => emit_override_scalar_to_string("Int64", val_expr)
                "uint64" => emit_override_scalar_to_string("UInt64", val_expr)
                "uint32" => emit_override_scalar_to_string("UInt32", val_expr)
                "uint16" => emit_override_scalar_to_string("UInt16", val_expr)
                "uint8" => emit_override_scalar_to_string("Byte", val_expr)
                "int16" => emit_override_scalar_to_string("Int16", val_expr)
                _ => emit_override_scalar_to_string("Int32", val_expr)
              }
            @ir.Num(_) => emit_override_scalar_to_string("Double", val_expr)
            @ir.Bool => emit_override_scalar_to_string("Bool", val_expr)
          }
      }
    @ir.Named(ir_name) =>
      match self.ir.def(ir_name) {
        Some(@ir.StringEnum(_)) => "(\{val_expr}).to_wire()"
        _ => "(\{val_expr}).to_json().stringify()"
      }
    @ir.JsonValue => "(\{val_expr}).stringify()"
    _ => "(\{self.emit_encode_expr(ft, val_expr, in_model=false)}).stringify()"
  }
}

///|
/// True if `emit_parse_header_expr(ft, ...)` can raise an error.
/// Used to avoid emitting a redundant `errdefer __sresp.close()` when all
/// declared response headers on a streaming operation are optional plain
/// strings or infallible JSON values (MoonBit warns `[0091]` on unused
/// `errdefer`).
fn GenContext::header_parse_can_raise(
  self : GenContext,
  ft : @ir.FieldType,
) -> Bool {
  match self.resolve_alias(ft) {
    @ir.Prim(p) =>
      match prim_override(p, self.cfg) {
        Some(target) => target != "String"
        None =>
          match p {
            @ir.Str(fmt) =>
              fmt == "uuid" ||
              fmt == "date-time" ||
              fmt == "binary" ||
              fmt == "bytes" ||
              fmt == "char"
            _ => true
          }
      }
    @ir.JsonValue => false
    @ir.List(inner) | @ir.Optional(inner) => self.header_parse_can_raise(inner)
    _ => true
  }
}

///|
/// Emit an expression parsing a response header string `raw_expr` into a typed
/// header value (for `HeaderIR`).
fn GenContext::emit_parse_header_expr(
  self : GenContext,
  ft : @ir.FieldType,
  raw_expr : String,
) -> String {
  let err_name = self.cfg.error_name
  let resolved = self.resolve_alias(ft)
  match resolved {
    @ir.Prim(p) =>
      match prim_override(p, self.cfg) {
        Some(target) => emit_override_parse_header(target, raw_expr, err_name)
        None =>
          match p {
            @ir.Str(fmt) =>
              match fmt {
                "uuid" =>
                  emit_override_parse_header("@uuid.UUID", raw_expr, err_name)
                "date-time" =>
                  emit_override_parse_header(
                    "@rjson.DateTime", raw_expr, err_name,
                  )
                "binary" | "bytes" =>
                  emit_override_parse_header("Bytes", raw_expr, err_name)
                "char" => emit_override_parse_header("Char", raw_expr, err_name)
                _ => emit_override_parse_header("String", raw_expr, err_name)
              }
            @ir.Int(fmt) =>
              match fmt {
                "int64" =>
                  emit_override_parse_header("Int64", raw_expr, err_name)
                "uint64" =>
                  emit_override_parse_header("UInt64", raw_expr, err_name)
                "uint32" =>
                  emit_override_parse_header("UInt32", raw_expr, err_name)
                "uint16" =>
                  emit_override_parse_header("UInt16", raw_expr, err_name)
                "uint8" =>
                  emit_override_parse_header("Byte", raw_expr, err_name)
                "int16" =>
                  emit_override_parse_header("Int16", raw_expr, err_name)
                _ => emit_override_parse_header("Int32", raw_expr, err_name)
              }
            @ir.Num(_) =>
              emit_override_parse_header("Double", raw_expr, err_name)
            @ir.Bool => emit_override_parse_header("Bool", raw_expr, err_name)
          }
      }
    @ir.Named(ir_name) => {
      let ty_str = render_type_expr(
        self.field_type_expr(@ir.Named(ir_name), in_model=false),
      )
      match self.ir.def(ir_name) {
        Some(@ir.StringEnum(_)) =>
          "(try ((@cjson.FromJson::from_json(@cjson.Json::string(\{raw_expr}), @rjson.JsonReader::root(@cjson.Json::null()).context())) : \{ty_str}) catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
        _ =>
          "(try { let __hj = @rjson.parse_json(\{raw_expr}); ((@cjson.FromJson::from_json(__hj, @rjson.JsonReader::root(__hj).context())) : \{ty_str}) } catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
      }
    }
    @ir.JsonValue =>
      "(try @rjson.parse_json(\{raw_expr}) catch { _ => @cjson.Json::string(\{raw_expr}) })"
    @ir.List(inner) => {
      let inner_ty = render_type_expr(
        self.field_type_expr(inner, in_model=false),
      )
      let item_dec = self.emit_parse_header_expr(inner, "__h_item")
      "{ let __arr : Array[\{inner_ty}] = []; for __seg in (\{raw_expr}).split(\",\") { let __h_item = __seg.to_owned().trim().to_owned(); if !__h_item.is_empty() { __arr.push(\{item_dec}) } }; __arr }"
    }
    @ir.Optional(inner) => {
      let inner_dec = self.emit_parse_header_expr(inner, raw_expr)
      let opt_ty = render_type_expr(
        self.field_type_expr(@ir.Optional(inner), in_model=false),
      )
      "(if \{raw_expr} == \"\" || \{raw_expr} == \"null\" { (None : \{opt_ty}) } else { Some(\{inner_dec}) })"
    }
    _ => {
      let dec = self.emit_decode_expr(ft, "__hr", in_model=false)
      "(try { let __hj = @rjson.parse_json(\{raw_expr}); let __hr = @rjson.JsonReader::root(__hj); \{dec} } catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=\{raw_expr}); raise __err } })"
    }
  }
}
