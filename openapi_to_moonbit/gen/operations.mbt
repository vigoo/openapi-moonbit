// Operation method emission: parameter encoding, request body serialization,
// response decoding (single, header-wrapped, multi-status enum, WebSocket 101),
// grouped into one file per tag group (plan 5.3, 5.4).

///|
fn is_success_status(status : @spec.StatusCode) -> Bool {
  match status {
    @spec.Code(c) => c >= 200 && c < 400
    @spec.Wildcard("2XX") | @spec.Wildcard("3XX") => true
    _ => false
  }
}

///|
fn status_variant_name(status : @spec.StatusCode) -> String {
  match status {
    @spec.Code(c) => "Status" + c.to_string()
    @spec.Wildcard(w) => "Status" + @name.to_pascal(w)
    @spec.Default => "Default"
  }
}

///|
fn status_match_pattern(status : @spec.StatusCode) -> String {
  match status {
    @spec.Code(c) => c.to_string()
    @spec.Wildcard("2XX") => "200..<300"
    @spec.Wildcard("3XX") => "300..<400"
    @spec.Wildcard("4XX") => "400..<500"
    @spec.Wildcard("5XX") => "500..<600"
    @spec.Wildcard("1XX") => "100..<200"
    _ => "_"
  }
}

///|
fn GenContext::response_body_type(
  self : GenContext,
  resp : @ir.ResponseIR,
) -> @doc.TypeExpr? {
  match resp.body_kind {
    @ir.Empty => None
    @ir.Json(ft) => Some(self.field_type_expr(ft, in_model=false))
    @ir.Binary => Some(@doc.Name("Bytes"))
    @ir.Text => Some(@doc.Name("String"))
    @ir.Stream(@ir.Sse) => Some(@doc.TypeExpr::qualified("stream", "SseStream"))
    @ir.Stream(@ir.Ndjson(ft)) =>
      Some(
        @doc.Applied(base=@doc.TypeExpr::qualified("stream", "NdjsonStream"), args=[
          self.field_type_expr(ft, in_model=false),
        ]),
      )
    @ir.Stream(@ir.Binary) =>
      Some(@doc.TypeExpr::qualified("stream", "BinaryStream"))
    @ir.Other(Some(ft)) => Some(self.field_type_expr(ft, in_model=false))
    @ir.Other(None) => Some(@doc.Name("Bytes"))
  }
}

///|
fn GenContext::response_body_can_eq(
  self : GenContext,
  resp : @ir.ResponseIR,
) -> Bool {
  match resp.body_kind {
    @ir.Empty | @ir.Binary | @ir.Text | @ir.Other(None) => true
    @ir.Stream(_) => false
    @ir.Json(ft) | @ir.Other(Some(ft)) =>
      field_type_can_eq(ft, self.cfg, self.can_eq)
  }
}

///|
fn GenContext::response_body_can_compare(
  self : GenContext,
  resp : @ir.ResponseIR,
) -> Bool {
  match resp.body_kind {
    @ir.Empty | @ir.Binary | @ir.Text | @ir.Other(None) => true
    @ir.Stream(_) => false
    @ir.Json(ft) | @ir.Other(Some(ft)) =>
      field_type_can_compare(ft, self.cfg, self.can_compare)
  }
}

///|
fn GenContext::emit_response_body_decode(
  self : GenContext,
  resp : @ir.ResponseIR,
) -> String {
  let err_name = self.cfg.error_name
  let json_decode = (ft : @ir.FieldType) => {
    if self.resolve_alias(ft) is @ir.JsonValue {
      "if __resp.body().is_empty() { @cjson.Json::null() } else { let __b = __resp.text(); try @rjson.parse_json(__b) catch { e => { let __err = \{err_name}::Decode(status=__resp.status(), message=e.to_string(), body=__b); raise __err } } }"
    } else {
      let dec = self.emit_decode_expr(ft, "__r", in_model=false)
      "self.decode_json_response(__resp, __r => \{dec})"
    }
  }
  match resp.body_kind {
    @ir.Empty => "()"
    @ir.Json(ft) => json_decode(ft)
    @ir.Binary => "__resp.body()"
    @ir.Text => "__resp.text()"
    @ir.Stream(@ir.Sse) =>
      "@stream.SseStream::new(@stream.ChunkedByteStream::from_bytes(__resp.body()) as &@stream.ByteStream)"
    @ir.Stream(@ir.Ndjson(ft)) => {
      let dec = self.emit_decode_expr(ft, "__r", in_model=false)
      "@stream.NdjsonStream::with_decoder(@stream.ChunkedByteStream::from_bytes(__resp.body()) as &@stream.ByteStream, (__j, __ctx) => { let __r = @rjson.JsonReader::new(__j, __ctx); \{dec} })"
    }
    @ir.Stream(@ir.Binary) =>
      "@stream.BinaryStream::new(@stream.ChunkedByteStream::from_bytes(__resp.body()) as &@stream.ByteStream)"
    @ir.Other(Some(ft)) => {
      let resolved = self.resolve_alias(ft)
      match resolved {
        @ir.Prim(@ir.Str(fmt)) if (fmt == "binary" || fmt == "bytes") &&
          self.cfg.format_override(fmt) is None => "__resp.body()"
        @ir.Prim(@ir.Str("")) => "__resp.text()"
        _ => json_decode(ft)
      }
    }
    @ir.Other(None) => "__resp.body()"
  }
}

///|
/// Emit an opt-in typed `<Op>Error` enum + `from_api_error(status~, body~)`
/// decoder for operations declaring `4xx`/`5xx`/`4XX`/`5XX`/`default` error
/// responses.
fn GenContext::emit_typed_error_enum(
  self : GenContext,
  op_pascal : String,
  error_resps : Array[@ir.ResponseIR],
  aux_type_namer : @name.Namer,
  aux_file : @doc.SourceFile,
) -> Unit {
  // Order exact codes before wildcards before default.
  let ordered : Array[@ir.ResponseIR] = []
  for r in error_resps {
    if r.status is @spec.Code(_) {
      ordered.push(r)
    }
  }
  for r in error_resps {
    if r.status is @spec.Wildcard(_) {
      ordered.push(r)
    }
  }
  for r in error_resps {
    if r.status is @spec.Default {
      ordered.push(r)
    }
  }
  let enum_name = aux_type_namer.unique_type(op_pascal + "Error")
  let var_namer = @name.Namer::new()
  let variants : Array[@doc.EnumVariant] = []
  let arms : Array[String] = []
  let mut eq_ok = true
  for r in ordered {
    let vname = var_namer.unique_type(status_variant_name(r.status))
    let pat = status_match_pattern(r.status)
    match r.body_kind {
      @ir.Empty => {
        variants.push({
          name: vname,
          payload: [],
          doc: @doc.DocComment::new(r.docs),
        })
        arms.push("  \{pat} => Option::Some(\{enum_name}::\{vname})")
      }
      @ir.Json(ft) => {
        if !field_type_can_eq(ft, self.cfg, self.can_eq) {
          eq_ok = false
        }
        let bt = self.field_type_expr(ft, in_model=false)
        variants.push({
          name: vname,
          payload: [(None, bt)],
          doc: @doc.DocComment::new(r.docs),
        })
        let dec = self.emit_decode_expr(ft, "__r", in_model=false)
        arms.push(
          "  \{pat} => try { let __j = @rjson.parse_json(body); let __r = @rjson.JsonReader::root(__j); Option::Some(\{enum_name}::\{vname}(\{dec})) } catch { _ => Option::None }",
        )
      }
      @ir.Text | @ir.Binary | @ir.Stream(_) | @ir.Other(_) => {
        variants.push({
          name: vname,
          payload: [(None, @doc.Name("String"))],
          doc: @doc.DocComment::new(r.docs),
        })
        arms.push("  \{pat} => Option::Some(\{enum_name}::\{vname}(body))")
      }
    }
  }
  let has_default = ordered.iter().any(r => r.status is @spec.Default)
  if !has_default {
    arms.push("  _ => Option::None")
  }
  let derives : Array[String] = ["Debug"]
  if eq_ok {
    derives.push("Eq")
  }
  aux_file.push(
    @doc.enum_item(
      @doc.DocComment::new([
        "Typed error responses declared for `\{op_pascal}`.",
      ]),
      {
        name: enum_name,
        type_params: [],
        vis: @doc.PubAll,
        variants,
        derives,
        non_exhaustive: false,
      },
    ),
  )
  let arms_str = arms.join("\n")
  let body_str = "ignore(body)\nif status < 400 {\n  return Option::None\n}\nmatch status {\n\{arms_str}\n}"
  aux_file.push(
    @doc.item(
      @doc.DocComment::new([
        "Decode an `Api(status~, body~, ..)` error into a typed `\{enum_name}`, if status and body match a declared error schema.",
      ]),
      @doc.Decl::Fn({
        self_type: Some(enum_name),
        name: "from_api_error",
        type_params: [],
        params: [
          @doc.FnParam::labelled("status", @doc.Name("Int32")),
          @doc.FnParam::labelled("body", @doc.Name("String")),
        ],
        return_type: Some(@doc.Name(enum_name).optional()),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: body_str,
      }),
    ),
  )
}

///|
/// True if `ft` resolves to a plain unformatted `String` (where `"null"` or `""`
/// could be a literal string header value rather than a null/absent marker).
fn GenContext::is_plain_string_header(
  self : GenContext,
  ft : @ir.FieldType,
) -> Bool {
  match self.resolve_alias(ft) {
    @ir.Prim(@ir.Str(fmt) as p) =>
      match prim_override(p, self.cfg) {
        Some(target) => target == "String"
        None =>
          fmt != "uuid" &&
          fmt != "date-time" &&
          fmt != "binary" &&
          fmt != "bytes" &&
          fmt != "char"
      }
    _ => false
  }
}

///|
/// Emit a small wrapper struct for a response carrying declared headers,
/// returning `(wrapper_type_expr, decode_expr)`.
fn GenContext::emit_response_wrapper(
  self : GenContext,
  struct_name : String,
  resp : @ir.ResponseIR,
  file : @doc.SourceFile,
) -> (@doc.TypeExpr, String) {
  let err_name = self.cfg.error_name
  let fields : Array[@doc.StructField] = []
  let field_namer = @name.Namer::new()
  let mut eq_ok = self.response_body_can_eq(resp)
  let mut cmp_ok = self.response_body_can_compare(resp)

  let body_ty = self.response_body_type(resp)
  let body_field_name : String? = match body_ty {
    Some(bt) => {
      let bn = field_namer.unique("body")
      fields.push({
        name: bn,
        ty: bt,
        mut_: false,
        vis: @doc.Private,
        doc: @doc.DocComment::new(["Decoded response body."]),
        attrs: [],
      })
      Some(bn)
    }
    None => None
  }

  let header_field_names : Array[(String, @ir.HeaderIR)] = []
  for h in resp.headers {
    let fname = field_namer.unique(h.name)
    if !field_type_can_eq(h.type_, self.cfg, self.can_eq) {
      eq_ok = false
    }
    if !field_type_can_compare(h.type_, self.cfg, self.can_compare) {
      cmp_ok = false
    }
    let base_ty = self.field_type_expr(h.type_, in_model=false)
    let ty = if h.required { base_ty } else { base_ty.optional() }
    let hdr_docs = if h.docs.is_empty() {
      ["Response header `\{h.wire}`."]
    } else {
      h.docs.copy()
    }
    if h.deprecated {
      hdr_docs.push("Deprecated.")
    }
    fields.push({
      name: fname,
      ty,
      mut_: false,
      vis: @doc.Private,
      doc: @doc.DocComment::new(hdr_docs),
      attrs: [],
    })
    header_field_names.push((fname, h))
  }

  let derives : Array[String] = ["Debug"]
  if eq_ok {
    derives.push("Eq")
  }
  if cmp_ok {
    derives.push("Compare")
  }
  file.push(
    @doc.struct_item(
      @doc.DocComment::new([
        "Response wrapper including declared response headers.",
      ]),
      { name: struct_name, type_params: [], vis: @doc.PubAll, fields, derives, },
    ),
  )

  // Decode block constructing the wrapper struct (caching `__resp.headers()` once)
  let lines : Array[String] = []
  let inits : Array[String] = []
  match body_field_name {
    Some(bn) => {
      let bdec = self.emit_response_body_decode(resp)
      lines.push("let \{bn} = \{bdec}")
      inits.push("\{bn},")
    }
    None => ()
  }
  if !header_field_names.is_empty() {
    lines.push("let __hdrs = __resp.headers()")
  }
  for pair in header_field_names {
    let (fname, h) = pair
    let wire_lit = mbt_string_lit(h.wire)
    let parse_expr = self.emit_parse_header_expr(h.type_, "__raw_hdr")
    let is_list = self.resolve_alias(h.type_) is @ir.List(_)
    let hdr_lookup = if is_list {
      "let __hdr_vals = __hdrs.get_all(\{wire_lit}); if __hdr_vals.is_empty() { (Option::None : String?) } else { Option::Some(__hdr_vals.join(\",\")) }"
    } else {
      "__hdrs.get(\{wire_lit})"
    }
    if h.required {
      lines.push(
        "let \{fname} = match { \{hdr_lookup} } {\n  Option::Some(__raw_hdr) => \{parse_expr}\n  Option::None => {\n    let __err = \{err_name}::Decode(status=__resp.status(), message=\"missing required response header: \" + \{wire_lit}, body=__resp.text())\n    raise __err\n  }\n}",
      )
    } else if self.is_plain_string_header(h.type_) {
      lines.push(
        "let \{fname} = match { \{hdr_lookup} } {\n  Option::Some(__raw_hdr) => Option::Some(\{parse_expr})\n  Option::None => Option::None\n}",
      )
    } else {
      lines.push(
        "let \{fname} = match { \{hdr_lookup} } {\n  Option::Some(__raw_hdr) if __raw_hdr != \"\" && __raw_hdr != \"null\" => Option::Some(\{parse_expr})\n  _ => Option::None\n}",
      )
    }
    inits.push("\{fname},")
  }
  lines.push("(\{struct_name}::{ " + inits.join(" ") + " })")
  (@doc.Name(struct_name), "{\n" + lines.join("\n") + "\n}")
}

///|
fn path_style_expr(style : @spec.ParameterStyle) -> String {
  match style {
    @spec.Label => "@encoding.PathStyle::Label"
    @spec.Matrix => "@encoding.PathStyle::Matrix"
    _ => "@encoding.PathStyle::Simple"
  }
}

///|
fn query_style_expr(style : @spec.ParameterStyle) -> String {
  match style {
    @spec.SpaceDelimited => "@encoding.QueryStyle::SpaceDelimited"
    @spec.PipeDelimited => "@encoding.QueryStyle::PipeDelimited"
    @spec.DeepObject => "@encoding.QueryStyle::DeepObject"
    _ => "@encoding.QueryStyle::Form"
  }
}

///|
fn GenContext::emit_record_pairs_stmts(
  self : GenContext,
  r : @ir.RecordDef,
  val_expr : String,
) -> String {
  let stmts : Array[String] = ["let __pairs : Array[(String, String)] = []"]
  for f in r.fields {
    let fw_lit = mbt_string_lit(f.wire)
    let access = "(\{val_expr}).\{f.name}"
    match f.presence {
      @ir.Required => {
        let s = self.emit_scalar_to_string(f.type_, access)
        stmts.push("__pairs.push((\{fw_lit}, \{s}))")
      }
      @ir.OptionalNullable if self.cfg.tri_state => {
        let s = self.emit_scalar_to_string(f.type_, "__rfv")
        stmts.push(
          "match \{access} { @model.NullableField::Value(__rfv) => __pairs.push((\{fw_lit}, \{s})); _ => () }",
        )
      }
      @ir.Optional | @ir.RequiredNullable | @ir.OptionalNullable => {
        let s = self.emit_scalar_to_string(f.type_, "__rfv")
        stmts.push(
          "match \{access} { Option::Some(__rfv) => __pairs.push((\{fw_lit}, \{s})); Option::None => () }",
        )
      }
    }
  }
  stmts.join("\n  ")
}

///|
fn GenContext::record_def_of(
  self : GenContext,
  ft : @ir.FieldType,
) -> @ir.RecordDef? {
  match ft {
    @ir.Named(name) =>
      match self.ir.def(name) {
        Some(@ir.Record(r)) => Some(r)
        _ => None
      }
    _ => None
  }
}

///|
fn GenContext::map_array_to_strings(
  self : GenContext,
  inner : @ir.FieldType,
  val_expr : String,
) -> String {
  let item_str = self.emit_scalar_to_string(inner, "__v")
  if item_str == "__v" {
    val_expr
  } else {
    "(\{val_expr}).map(__v => \{item_str})"
  }
}

///|
fn GenContext::path_param_uses_pre_encoded(
  self : GenContext,
  p : @ir.ParamIR,
) -> Bool {
  let resolved = self.resolve_alias(p.type_)
  match resolved {
    @ir.List(_) | @ir.MapTo(_) => true
    _ =>
      if self.record_def_of(resolved) is Some(_) {
        true
      } else {
        match p.style {
          @spec.Label | @spec.Matrix => true
          _ => false
        }
      }
  }
}

///|
fn GenContext::emit_path_param_encoding(
  self : GenContext,
  p : @ir.ParamIR,
  param_var : String,
  lines : Array[String],
) -> Unit {
  let wire_lit = mbt_string_lit(p.wire)
  let resolved = self.resolve_alias(p.type_)
  let is_opt = p.presence.is_optional()
  let emit_for = (val_expr : String) => {
    match resolved {
      @ir.List(inner) => {
        let arr_expr = self.map_array_to_strings(inner, val_expr)
        let style = path_style_expr(p.style)
        let exp = if p.explode { "true" } else { "false" }
        "__path_pre_encoded.push((\{wire_lit}, @encoding.format_path_array(\{wire_lit}, \{arr_expr}, style=\{style}, explode=\{exp})))"
      }
      @ir.MapTo(inner) => {
        let item_str = self.emit_scalar_to_string(inner, "__mv")
        let style = path_style_expr(p.style)
        let exp = if p.explode { "true" } else { "false" }
        "{\n  let __pairs : Array[(String, String)] = []\n  for __mk, __mv in \{val_expr} { __pairs.push((__mk, \{item_str})) }\n  __path_pre_encoded.push((\{wire_lit}, @encoding.format_path_object(\{wire_lit}, __pairs, style=\{style}, explode=\{exp})))\n}"
      }
      _ =>
        match self.record_def_of(resolved) {
          Some(rec) => {
            let pairs_code = self.emit_record_pairs_stmts(rec, val_expr)
            let style = path_style_expr(p.style)
            let exp = if p.explode { "true" } else { "false" }
            "{\n  \{pairs_code}\n  __path_pre_encoded.push((\{wire_lit}, @encoding.format_path_object(\{wire_lit}, __pairs, style=\{style}, explode=\{exp})))\n}"
          }
          None => {
            let scalar = self.emit_scalar_to_string(p.type_, val_expr)
            match p.style {
              @spec.Simple => "__path_params.push((\{wire_lit}, \{scalar}))"
              @spec.Label =>
                "__path_pre_encoded.push((\{wire_lit}, \".\" + @encoding.percent_encode(\{scalar})))"
              @spec.Matrix =>
                "__path_pre_encoded.push((\{wire_lit}, \";\" + @encoding.percent_encode(\{wire_lit}) + \"=\" + @encoding.percent_encode(\{scalar})))"
              _ => "__path_params.push((\{wire_lit}, \{scalar}))"
            }
          }
        }
    }
  }
  if is_opt {
    let inner = emit_for("__pv")
    lines.push(
      "match \{param_var} {\n  Option::Some(__pv) => {\n    \{inner}\n  }\n  Option::None => ()\n}",
    )
  } else {
    lines.push(emit_for(param_var))
  }
}

///|
fn GenContext::emit_query_param_encoding(
  self : GenContext,
  p : @ir.ParamIR,
  param_var : String,
  lines : Array[String],
) -> Unit {
  let wire_lit = mbt_string_lit(p.wire)
  let resolved = self.resolve_alias(p.type_)
  let is_opt = p.presence.is_optional()
  let style = query_style_expr(p.style)
  let exp = if p.explode { "true" } else { "false" }
  let emit_for = (val_expr : String) => {
    match resolved {
      @ir.List(inner) => {
        let arr_expr = self.map_array_to_strings(inner, val_expr)
        "let _ = __qb.add_array(\{wire_lit}, \{arr_expr}, style=\{style}, explode=\{exp})"
      }
      @ir.MapTo(inner) => {
        let item_str = self.emit_scalar_to_string(inner, "__mv")
        "{\n  let __pairs : Array[(String, String)] = []\n  for __mk, __mv in \{val_expr} { __pairs.push((__mk, \{item_str})) }\n  let _ = __qb.add_object(\{wire_lit}, __pairs, style=\{style}, explode=\{exp})\n}"
      }
      _ =>
        match self.record_def_of(resolved) {
          Some(rec) => {
            let pairs_code = self.emit_record_pairs_stmts(rec, val_expr)
            "{\n  \{pairs_code}\n  let _ = __qb.add_object(\{wire_lit}, __pairs, style=\{style}, explode=\{exp})\n}"
          }
          None => {
            let scalar = self.emit_scalar_to_string(p.type_, val_expr)
            "let _ = __qb.add_scalar(\{wire_lit}, \{scalar})"
          }
        }
    }
  }
  if is_opt {
    let inner = emit_for("__qv")
    lines.push(
      "match \{param_var} {\n  Option::Some(__qv) => {\n    \{inner}\n  }\n  Option::None => ()\n}",
    )
  } else {
    lines.push(emit_for(param_var))
  }
}

///|
fn GenContext::emit_header_param_encoding(
  self : GenContext,
  p : @ir.ParamIR,
  param_var : String,
  lines : Array[String],
) -> Unit {
  let wire_lit = mbt_string_lit(p.wire)
  let is_cookie_hdr = p.wire.to_lower() == "cookie"
  let resolved = self.resolve_alias(p.type_)
  let is_opt = p.presence.is_optional()
  let exp = if p.explode { "true" } else { "false" }
  let set_hdr = (v : String) => {
    if is_cookie_hdr {
      "append_cookie(__req.headers(), \{v})"
    } else {
      "__req.headers().set(\{wire_lit}, \{v})"
    }
  }
  let emit_for = (val_expr : String) => {
    match resolved {
      @ir.List(inner) => {
        let arr_expr = self.map_array_to_strings(inner, val_expr)
        set_hdr("@encoding.format_header_array(\{arr_expr}, explode=\{exp})")
      }
      @ir.MapTo(inner) => {
        let item_str = self.emit_scalar_to_string(inner, "__mv")
        "{\n  let __pairs : Array[(String, String)] = []\n  for __mk, __mv in \{val_expr} { __pairs.push((__mk, \{item_str})) }\n  \{set_hdr("@encoding.format_header_object(__pairs, explode=" + exp + ")")}\n}"
      }
      _ =>
        match self.record_def_of(resolved) {
          Some(rec) => {
            let pairs_code = self.emit_record_pairs_stmts(rec, val_expr)
            "{\n  \{pairs_code}\n  \{set_hdr("@encoding.format_header_object(__pairs, explode=" + exp + ")")}\n}"
          }
          None => {
            let scalar = self.emit_scalar_to_string(p.type_, val_expr)
            set_hdr(scalar)
          }
        }
    }
  }
  if is_opt {
    let inner = emit_for("__hv")
    lines.push(
      "match \{param_var} {\n  Option::Some(__hv) => {\n    \{inner}\n  }\n  Option::None => ()\n}",
    )
  } else {
    lines.push(emit_for(param_var))
  }
}

///|
fn GenContext::emit_cookie_param_encoding(
  self : GenContext,
  p : @ir.ParamIR,
  param_var : String,
  lines : Array[String],
) -> Unit {
  let wire_lit = mbt_string_lit(p.wire)
  let resolved = self.resolve_alias(p.type_)
  let is_opt = p.presence.is_optional()
  let exp = if p.explode { "true" } else { "false" }
  let emit_for = (val_expr : String) => {
    match resolved {
      @ir.List(inner) => {
        let arr_expr = self.map_array_to_strings(inner, val_expr)
        "append_cookie(__req.headers(), @encoding.format_cookie_array(\{wire_lit}, \{arr_expr}, explode=\{exp}))"
      }
      @ir.MapTo(inner) => {
        let item_str = self.emit_scalar_to_string(inner, "__mv")
        "{\n  let __pairs : Array[(String, String)] = []\n  for __mk, __mv in \{val_expr} { __pairs.push((__mk, \{item_str})) }\n  append_cookie(__req.headers(), @encoding.format_cookie_object(\{wire_lit}, __pairs, explode=\{exp}))\n}"
      }
      _ =>
        match self.record_def_of(resolved) {
          Some(rec) => {
            let pairs_code = self.emit_record_pairs_stmts(rec, val_expr)
            "{\n  \{pairs_code}\n  append_cookie(__req.headers(), @encoding.format_cookie_object(\{wire_lit}, __pairs, explode=\{exp}))\n}"
          }
          None => {
            let scalar = self.emit_scalar_to_string(p.type_, val_expr)
            "append_cookie(__req.headers(), @encoding.format_cookie_scalar(\{wire_lit}, \{scalar}))"
          }
        }
    }
  }
  if is_opt {
    let inner = emit_for("__cv")
    lines.push(
      "match \{param_var} {\n  Option::Some(__cv) => {\n    \{inner}\n  }\n  Option::None => ()\n}",
    )
  } else {
    lines.push(emit_for(param_var))
  }
}

///|
fn GenContext::build_operation(
  self : GenContext,
  op : @ir.OpIR,
  trait_name : String,
  group_uses_transport : Bool,
  aux_file : @doc.SourceFile,
  aux_type_namer : @name.Namer,
) -> (String, @doc.TraitMethod, @doc.Item) {
  let method_name = self.op_method_name(op)
  let op_pascal = @name.ident_pascal(method_name)
  let client_name = self.cfg.client_name
  let err_name = self.cfg.error_name
  let client_ty = @doc.Applied(base=@doc.Name(client_name), args=[
    @doc.Name("T"),
  ])

  // Allocate collision-free parameter names for params + body/multipart parts
  // (reserving internal variable names so user params can never shadow them).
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
  let is_ws = is_ws_operation(op)
  if is_ws {
    param_namer.reserve("protocols")
  }
  let bound_params : Array[(String, @ir.ParamIR)] = []
  for p in op.params {
    let pname = param_namer.unique(p.name)
    bound_params.push((pname, p))
  }

  let required_fn_params : Array[@doc.FnParam] = [
    @doc.FnParam::positional("self", client_ty),
  ]
  let optional_fn_params : Array[@doc.FnParam] = []

  for pair in bound_params {
    let (pname, p) = pair
    let base_ty = self.field_type_expr(p.type_, in_model=false)
    if p.presence.is_optional() {
      optional_fn_params.push(@doc.FnParam::optional(pname, base_ty))
    } else {
      required_fn_params.push(@doc.FnParam::labelled(pname, base_ty))
    }
  }

  // Body parameters
  let mut json_body_var : (String, @ir.FieldType, String, Bool)? = None
  let mut bin_body_var : (String, String, Bool)? = None
  let mut text_body_var : (String, String, Bool)? = None
  let mp_part_vars : Array[(String, String?, @ir.MultipartPartIR)] = []
  let mut mp_body_required = true
  let form_part_vars : Array[(String, @ir.MultipartPartIR)] = []
  let mut form_body_required = true
  match op.body {
    @ir.Json(ft, content_type~, required~, ..) => {
      let bname = param_namer.unique("body")
      let ty = self.field_type_expr(ft, in_model=false)
      if required {
        required_fn_params.push(@doc.FnParam::labelled(bname, ty))
      } else {
        optional_fn_params.push(@doc.FnParam::optional(bname, ty))
      }
      json_body_var = Some((bname, ft, content_type, required))
    }
    @ir.Binary(content_type~, required~, ..) => {
      let bname = param_namer.unique("body")
      if required {
        required_fn_params.push(
          @doc.FnParam::labelled(bname, @doc.Name("Bytes")),
        )
      } else {
        optional_fn_params.push(
          @doc.FnParam::optional(bname, @doc.Name("Bytes")),
        )
      }
      bin_body_var = Some((bname, content_type, required))
    }
    @ir.Text(content_type~, required~, ..) => {
      let bname = param_namer.unique("body")
      if required {
        required_fn_params.push(
          @doc.FnParam::labelled(bname, @doc.Name("String")),
        )
      } else {
        optional_fn_params.push(
          @doc.FnParam::optional(bname, @doc.Name("String")),
        )
      }
      text_body_var = Some((bname, content_type, required))
    }
    @ir.Multipart(parts, required~, ..) => {
      mp_body_required = required
      for part in parts {
        let pname = param_namer.unique(part.name)
        let ty = if part.is_binary {
          @doc.Name("Bytes")
        } else {
          self.field_type_expr(part.type_, in_model=false)
        }
        if required && part.required {
          required_fn_params.push(@doc.FnParam::labelled(pname, ty))
        } else {
          optional_fn_params.push(@doc.FnParam::optional(pname, ty))
        }
        let fn_var : String? = if part.is_binary {
          let fname = param_namer.unique(pname + "_filename")
          optional_fn_params.push(
            @doc.FnParam::optional(fname, @doc.Name("String")),
          )
          Some(fname)
        } else {
          None
        }
        mp_part_vars.push((pname, fn_var, part))
      }
    }
    @ir.FormUrlEncoded(parts, required~, ..) => {
      form_body_required = required
      for part in parts {
        let pname = param_namer.unique(part.name)
        let ty = self.field_type_expr(part.type_, in_model=false)
        if required && part.required {
          required_fn_params.push(@doc.FnParam::labelled(pname, ty))
        } else {
          optional_fn_params.push(@doc.FnParam::optional(pname, ty))
        }
        form_part_vars.push((pname, part))
      }
    }
    @ir.NoBody => ()
  }
  if is_ws {
    optional_fn_params.push(
      @doc.FnParam::optional("protocols", @doc.Name("String").array()),
    )
  }

  let fn_params : Array[@doc.FnParam] = []
  let trait_params : Array[@doc.FnParam] = [
    @doc.FnParam::positional("self", @doc.Name("Self")),
  ]
  for i, p in required_fn_params {
    fn_params.push(p)
    if i > 0 {
      trait_params.push(p)
    }
  }
  for p in optional_fn_params {
    fn_params.push(p)
    trait_params.push(p)
  }

  // Build request assembly statements
  let body_lines : Array[String] = []
  let has_path_params = bound_params
    .iter()
    .any(pair => pair.1.location is @spec.Path)
  let has_query_params = bound_params
    .iter()
    .any(pair => pair.1.location is @spec.Query)

  if has_path_params {
    let needs_pre_encoded = bound_params
      .iter()
      .any(pair => {
        pair.1.location is @spec.Path &&
        self.path_param_uses_pre_encoded(pair.1)
      })
    body_lines.push("let __path_params : Array[(String, String)] = []")
    if needs_pre_encoded {
      body_lines.push("let __path_pre_encoded : Array[(String, String)] = []")
    }
    for pair in bound_params {
      if pair.1.location is @spec.Path {
        self.emit_path_param_encoding(pair.1, pair.0, body_lines)
      }
    }
    let tpl_lit = mbt_string_lit(op.path)
    if needs_pre_encoded {
      body_lines.push(
        "let __path = self.expand_op_path(\{tpl_lit}, __path_params, pre_encoded=__path_pre_encoded)",
      )
    } else {
      body_lines.push(
        "let __path = self.expand_op_path(\{tpl_lit}, __path_params)",
      )
    }
  } else {
    body_lines.push("let __path = \{mbt_string_lit(op.path)}")
  }

  let query_arg = if has_query_params {
    body_lines.push("let __qb = @encoding.QueryBuilder::new()")
    for pair in bound_params {
      if pair.1.location is @spec.Query {
        self.emit_query_param_encoding(pair.1, pair.0, body_lines)
      }
    }
    ", query=__qb.build()"
  } else {
    ""
  }

  let apply_auth = if self.spec_declares_security {
    !op.security.is_empty()
  } else {
    true
  }
  let auth_arg = if apply_auth { "" } else { ", apply_auth=false" }
  let server_arg = match op.servers {
    [first, ..] => ", base_url_override=\{mbt_string_lit(first.default_url())}"
    [] => ""
  }
  body_lines.push(
    "let __req = self.prepare_request(http_method=\{mbt_string_lit(op.http_method.to_wire())}, path=__path\{query_arg}\{auth_arg}\{server_arg})",
  )

  let mut ws_proto_param : (String, @ir.ParamIR)? = None
  for pair in bound_params {
    match pair.1.location {
      @spec.Header => {
        let lower_wire = pair.1.wire.to_lower()
        if is_ws &&
          (
            lower_wire == "sec-websocket-protocol" ||
            lower_wire == "sec-web-socket-protocol"
          ) {
          ws_proto_param = Some(pair)
        } else {
          self.emit_header_param_encoding(pair.1, pair.0, body_lines)
        }
      }
      @spec.Cookie =>
        self.emit_cookie_param_encoding(pair.1, pair.0, body_lines)
      _ => ()
    }
  }

  // Request body serialization
  match json_body_var {
    Some((bname, ft, ct, required)) => {
      let ct_lit = mbt_string_lit(ct)
      if required {
        let enc = self.emit_encode_expr(ft, bname, in_model=false)
        body_lines.push(
          "let _ = __req.with_body(content_type=\{ct_lit}, body=@runtime.utf8_encode((\{enc}).stringify()))",
        )
      } else {
        let enc = self.emit_encode_expr(ft, "__bv", in_model=false)
        body_lines.push(
          "match \{bname} {\n  Option::Some(__bv) => { let _ = __req.with_body(content_type=\{ct_lit}, body=@runtime.utf8_encode((\{enc}).stringify())) }\n  Option::None => ()\n}",
        )
      }
    }
    None => ()
  }
  match bin_body_var {
    Some((bname, ct, required)) => {
      let ct_lit = mbt_string_lit(ct)
      if required {
        body_lines.push(
          "let _ = __req.with_body(content_type=\{ct_lit}, body=\{bname})",
        )
      } else {
        body_lines.push(
          "match \{bname} {\n  Option::Some(__bv) => { let _ = __req.with_body(content_type=\{ct_lit}, body=__bv) }\n  Option::None => ()\n}",
        )
      }
    }
    None => ()
  }
  match text_body_var {
    Some((bname, ct, required)) => {
      let ct_lit = mbt_string_lit(ct)
      if required {
        body_lines.push(
          "let _ = __req.with_body(content_type=\{ct_lit}, body=@runtime.utf8_encode(\{bname}))",
        )
      } else {
        body_lines.push(
          "match \{bname} {\n  Option::Some(__bv) => { let _ = __req.with_body(content_type=\{ct_lit}, body=@runtime.utf8_encode(__bv)) }\n  Option::None => ()\n}",
        )
      }
    }
    None => ()
  }
  if !form_part_vars.is_empty() {
    body_lines.push("let __fb = @encoding.FormUrlEncodedBuilder::new()")
    if !form_body_required {
      body_lines.push("let mut __has_form = false")
    }
    for pair in form_part_vars {
      let (pname, part) = pair
      let wire_lit = mbt_string_lit(part.wire)
      let emit_field = (v_expr : String) => {
        match self.resolve_alias(part.type_) {
          @ir.List(inner) => {
            let item_fmt = self.emit_scalar_to_string(inner, "__fi")
            "for __fi in \{v_expr} { let _ = __fb.add(\{wire_lit}, \{item_fmt}) }"
          }
          _ => {
            let fmt_expr = self.emit_scalar_to_string(part.type_, v_expr)
            "let _ = __fb.add(\{wire_lit}, \{fmt_expr})"
          }
        }
      }
      if form_body_required && part.required {
        body_lines.push(emit_field(pname))
      } else {
        let inner = emit_field("__fv")
        if !form_body_required {
          body_lines.push(
            "match \{pname} {\n  Option::Some(__fv) => { \{inner}; __has_form = true }\n  Option::None => ()\n}",
          )
        } else {
          body_lines.push(
            "match \{pname} {\n  Option::Some(__fv) => { \{inner} }\n  Option::None => ()\n}",
          )
        }
      }
    }
    if form_body_required {
      body_lines.push("let (__fb_ct, __fb_body) = __fb.build()")
      body_lines.push(
        "let _ = __req.with_body(content_type=__fb_ct, body=__fb_body)",
      )
    } else {
      body_lines.push(
        "if __has_form {\n  let (__fb_ct, __fb_body) = __fb.build()\n  let _ = __req.with_body(content_type=__fb_ct, body=__fb_body)\n}",
      )
    }
  } else if op.body is @ir.FormUrlEncoded(_, required=true, ..) {
    body_lines.push(
      "let (__fb_ct, __fb_body) = @encoding.FormUrlEncodedBuilder::new().build()",
    )
    body_lines.push(
      "let _ = __req.with_body(content_type=__fb_ct, body=__fb_body)",
    )
  }
  if !mp_part_vars.is_empty() {
    body_lines.push("let __mb = @encoding.MultipartBuilder::new()")
    if !mp_body_required {
      body_lines.push("let mut __has_mp = false")
    }
    for entry in mp_part_vars {
      let (pname, fn_var, part) = entry
      let wire_lit = mbt_string_lit(part.wire)
      let ct_arg = match part.content_type {
        Some(ct) => ", content_type=\{mbt_string_lit(ct)}"
        None => ""
      }
      let fn_arg = match fn_var {
        Some(f) => ", filename?=\{f}"
        None => ""
      }
      let emit_part = (v_expr : String) => {
        if part.is_binary {
          "let _ = __mb.add_binary(name=\{wire_lit}\{fn_arg}\{ct_arg}, data=\{v_expr})"
        } else {
          let resolved_part = self.resolve_alias(part.type_)
          let is_bytes_override = (fmt : String) => {
            match self.cfg.format_override(fmt) {
              None | Some("Bytes") => true
              Some(_) => false
            }
          }
          match resolved_part {
            @ir.List(inner) if self.resolve_alias(inner)
              is @ir.Prim(@ir.Str("binary" | "bytes" as fmt)) &&
              is_bytes_override(fmt) =>
              "for __bi in \{v_expr} { let _ = __mb.add_binary(name=\{wire_lit}\{ct_arg}, data=__bi) }"
            @ir.Prim(@ir.Str("binary" | "bytes" as fmt)) if is_bytes_override(
                fmt,
              ) =>
              "let _ = __mb.add_binary(name=\{wire_lit}\{ct_arg}, data=\{v_expr})"
            @ir.Prim(_) => {
              let str_expr = self.emit_scalar_to_string(part.type_, v_expr)
              match part.content_type {
                Some(ct) =>
                  "let _ = __mb.add_part(name=\{wire_lit}, content_type=\{mbt_string_lit(ct)}, data=@runtime.utf8_encode(\{str_expr}))"
                None =>
                  "let _ = __mb.add_text(name=\{wire_lit}, value=\{str_expr})"
              }
            }
            @ir.Named(ir_name) if self.ir.def(ir_name)
              is Some(@ir.StringEnum(_)) => {
              let str_expr = self.emit_scalar_to_string(part.type_, v_expr)
              match part.content_type {
                Some(ct) =>
                  "let _ = __mb.add_part(name=\{wire_lit}, content_type=\{mbt_string_lit(ct)}, data=@runtime.utf8_encode(\{str_expr}))"
                None =>
                  "let _ = __mb.add_text(name=\{wire_lit}, value=\{str_expr})"
              }
            }
            _ => {
              let enc = self.emit_encode_expr(
                part.type_,
                v_expr,
                in_model=false,
              )
              match part.content_type {
                Some(ct) =>
                  "let _ = __mb.add_part(name=\{wire_lit}, content_type=\{mbt_string_lit(ct)}, data=@runtime.utf8_encode((\{enc}).stringify()))"
                None => "let _ = __mb.add_json(name=\{wire_lit}, json=\{enc})"
              }
            }
          }
        }
      }
      if mp_body_required && part.required {
        body_lines.push(emit_part(pname))
      } else {
        let inner = emit_part("__pv")
        let ignore_fn = match fn_var {
          Some(f) => "ignore(\{f}); "
          None => ""
        }
        if !mp_body_required {
          body_lines.push(
            "match \{pname} {\n  Option::Some(__pv) => { \{inner}; __has_mp = true }\n  Option::None => { \{ignore_fn}() }\n}",
          )
        } else {
          body_lines.push(
            "match \{pname} {\n  Option::Some(__pv) => { \{inner} }\n  Option::None => { \{ignore_fn}() }\n}",
          )
        }
      }
    }
    if mp_body_required {
      body_lines.push("let (__mp_ct, __mp_body) = __mb.build()")
      body_lines.push(
        "let _ = __req.with_body(content_type=__mp_ct, body=__mp_body)",
      )
    } else {
      body_lines.push(
        "if __has_mp {\n  let (__mp_ct, __mp_body) = __mb.build()\n  let _ = __req.with_body(content_type=__mp_ct, body=__mp_body)\n}",
      )
    }
  }

  // Dispatch & response decoding
  let op_is_stream = is_streaming_operation(op)
  let return_ty : @doc.TypeExpr = if is_ws {
    body_lines.push(
      "let __dialer = match self.ws_dialer {\n  Option::Some(d) => d\n  Option::None => {\n    let __err = \{err_name}::InvalidParam(name=\"ws_dialer\", message=\"WebSocket operation requires a WebSocketDialer\")\n    raise __err\n  }\n}",
    )
    body_lines.push("let __ws_url = http_url_to_ws(__req.url())")
    match ws_proto_param {
      Some((pname, p)) => {
        body_lines.push("let __protocols : Array[String] = []")
        let emit_proto_push = (val_expr : String) => {
          match self.resolve_alias(p.type_) {
            @ir.List(inner) => {
              let item_fmt = self.emit_scalar_to_string(inner, "__hp_item")
              "for __hp_item in \{val_expr} {\n  let __t = (\{item_fmt}).trim().to_owned()\n  if !__t.is_empty() && !__protocols.contains(__t) { __protocols.push(__t) }\n}"
            }
            _ => {
              let fmt_expr = self.emit_scalar_to_string(p.type_, val_expr)
              "for __seg in (\{fmt_expr}).split(\",\") {\n  let __t = __seg.trim().to_owned()\n  if !__t.is_empty() && !__protocols.contains(__t) { __protocols.push(__t) }\n}"
            }
          }
        }
        if p.presence.is_optional() {
          let inner = emit_proto_push("__hp")
          body_lines.push(
            "match \{pname} {\n  Option::Some(__hp) => {\n    \{inner}\n  }\n  Option::None => ()\n}",
          )
        } else {
          body_lines.push(emit_proto_push(pname))
        }
        body_lines.push(
          "match protocols {\n  Option::Some(__extra) => {\n    for __p in __extra {\n      if !__protocols.contains(__p) { __protocols.push(__p) }\n    }\n  }\n  Option::None => ()\n}",
        )
      }
      None => body_lines.push("let __protocols = protocols.unwrap_or([])")
    }
    body_lines.push(
      "try __dialer.dial(url=__ws_url, headers=__req.headers(), protocols=__protocols) catch { e => { let __err = \{err_name}::WebSocket(e); raise __err } }",
    )
    @doc.TypeExpr::qualified("ws", "WsConn").object()
  } else {
    // Exact status codes before wildcards (OpenAPI 3.0.3 §4.7.15)
    let exact_resps : Array[@ir.ResponseIR] = []
    let wildcard_resps : Array[@ir.ResponseIR] = []
    let mut default_resp : @ir.ResponseIR? = None
    let error_resps : Array[@ir.ResponseIR] = []
    for r in op.responses {
      if is_success_status(r.status) {
        if r.status is @spec.Code(_) {
          exact_resps.push(r)
        } else {
          wildcard_resps.push(r)
        }
      } else if r.status is @spec.Default {
        default_resp = Some(r)
        error_resps.push(r)
      } else {
        error_resps.push(r)
      }
    }
    let success_resps : Array[@ir.ResponseIR] = []
    for r in exact_resps {
      success_resps.push(r)
    }
    for r in wildcard_resps {
      success_resps.push(r)
    }
    if self.cfg.emit_typed_errors && !error_resps.is_empty() {
      self.emit_typed_error_enum(
        op_pascal, error_resps, aux_type_namer, aux_file,
      )
    }

    // Build decode expression for one response arm (either from `__sresp` when
    // `op_is_stream`, or directly from buffered `__resp`).
    let build_arm_decode = fn(
      r : @ir.ResponseIR,
      wrap_stem : String,
    ) -> (@doc.TypeExpr, String) {
      if op_is_stream {
        match r.body_kind {
          @ir.Stream(kind) => {
            let (stream_ty, stream_expr) = match kind {
              @ir.Sse =>
                (
                  @doc.TypeExpr::qualified("stream", "SseStream"),
                  "@stream.SseStream::new(__sresp.body())",
                )
              @ir.Ndjson(ft) => {
                let dec = self.emit_decode_expr(ft, "__r", in_model=false)
                (
                  @doc.Applied(
                    base=@doc.TypeExpr::qualified("stream", "NdjsonStream"),
                    args=[self.field_type_expr(ft, in_model=false)],
                  ),
                  "@stream.NdjsonStream::with_decoder(__sresp.body(), (__j, __ctx) => { let __r = @rjson.JsonReader::new(__j, __ctx); \{dec} })",
                )
              }
              @ir.Binary =>
                (
                  @doc.TypeExpr::qualified("stream", "BinaryStream"),
                  "@stream.BinaryStream::new(__sresp.body())",
                )
            }
            if r.headers.is_empty() {
              (stream_ty, stream_expr)
            } else {
              let wrap_name = aux_type_namer.unique_type(wrap_stem)
              let field_namer = @name.Namer::new()
              let body_fname = field_namer.unique("body")
              let fields : Array[@doc.StructField] = [
                {
                  name: body_fname,
                  ty: stream_ty,
                  mut_: false,
                  vis: @doc.Private,
                  doc: @doc.DocComment::new(["Streaming response body."]),
                  attrs: [],
                },
              ]
              let hlines : Array[String] = [
                "let __resp = __sresp", "let __hdrs = __resp.headers()",
              ]
              let inits : Array[String] = ["\{body_fname}: \{stream_expr},"]
              let mut any_header_can_raise = false
              for h in r.headers {
                if h.required || self.header_parse_can_raise(h.type_) {
                  any_header_can_raise = true
                }
                let fname = field_namer.unique(h.name)
                let base_ty = self.field_type_expr(h.type_, in_model=false)
                let ty = if h.required { base_ty } else { base_ty.optional() }
                let hdr_docs = if h.docs.is_empty() {
                  ["Response header `\{h.wire}`."]
                } else {
                  h.docs.copy()
                }
                if h.deprecated {
                  hdr_docs.push("Deprecated.")
                }
                fields.push({
                  name: fname,
                  ty,
                  mut_: false,
                  vis: @doc.Private,
                  doc: @doc.DocComment::new(hdr_docs),
                  attrs: [],
                })
                let wire_lit = mbt_string_lit(h.wire)
                let parse_expr = self.emit_parse_header_expr(
                  h.type_,
                  "__raw_hdr",
                )
                let is_list = self.resolve_alias(h.type_) is @ir.List(_)
                let hdr_lookup = if is_list {
                  "let __hdr_vals = __hdrs.get_all(\{wire_lit}); if __hdr_vals.is_empty() { (Option::None : String?) } else { Option::Some(__hdr_vals.join(\",\")) }"
                } else {
                  "__hdrs.get(\{wire_lit})"
                }
                if h.required {
                  hlines.push(
                    "let \{fname} = match { \{hdr_lookup} } {\n  Option::Some(__raw_hdr) => \{parse_expr}\n  Option::None => {\n    let __err = \{err_name}::Decode(status=__resp.status(), message=\"missing required response header: \" + \{wire_lit}, body=\"\")\n    raise __err\n  }\n}",
                  )
                } else if self.is_plain_string_header(h.type_) {
                  hlines.push(
                    "let \{fname} = match { \{hdr_lookup} } {\n  Option::Some(__raw_hdr) => Option::Some(\{parse_expr})\n  Option::None => Option::None\n}",
                  )
                } else {
                  hlines.push(
                    "let \{fname} = match { \{hdr_lookup} } {\n  Option::Some(__raw_hdr) if __raw_hdr != \"\" && __raw_hdr != \"null\" => Option::Some(\{parse_expr})\n  _ => Option::None\n}",
                  )
                }
                inits.push("\{fname},")
              }
              aux_file.push(
                @doc.struct_item(
                  @doc.DocComment::new([
                    "Streaming response wrapper including declared response headers.",
                  ]),
                  {
                    name: wrap_name,
                    type_params: [],
                    vis: @doc.PubAll,
                    fields,
                    derives: [],
                  },
                ),
              )
              hlines.push("(\{wrap_name}::{ " + inits.join(" ") + " })")
              let inner_block = hlines.join("\n")
              let block_expr = if any_header_can_raise {
                "{\nerrdefer __sresp.close()\n\{inner_block}\n}"
              } else {
                "{\n\{inner_block}\n}"
              }
              (@doc.Name(wrap_name), block_expr)
            }
          }
          _ => {
            // Non-streaming arm inside a multi-status streaming operation:
            // buffer the stream into a `@runtime.Response` and decode normally.
            let (ty, dec_expr) = if !r.headers.is_empty() {
              let wrap_name = aux_type_namer.unique_type(wrap_stem)
              self.emit_response_wrapper(wrap_name, r, aux_file)
            } else {
              let ty = self.response_body_type(r).unwrap_or(@doc.Name("Unit"))
              (ty, self.emit_response_body_decode(r))
            }
            let buf_decode = "{\n  let __raw_body = try __sresp.read_all() catch { e => { let __err = \{err_name}::Transport(e); raise __err } }\n  let __resp = @runtime.Response::new(status=__sresp.status(), headers=__sresp.headers(), body=__raw_body)\n  \{dec_expr}\n}"
            (ty, buf_decode)
          }
        }
      } else if !r.headers.is_empty() {
        let wrap_name = aux_type_namer.unique_type(wrap_stem)
        self.emit_response_wrapper(wrap_name, r, aux_file)
      } else {
        let ty = self.response_body_type(r).unwrap_or(@doc.Name("Unit"))
        (ty, self.emit_response_body_decode(r))
      }
    }

    if op_is_stream {
      body_lines.push("let __sresp = self.send_stream_request(__req)")
    } else {
      body_lines.push("let __resp = self.send_request(__req)")
    }
    let status_expr = if op_is_stream {
      "__sresp.status()"
    } else {
      "__resp.status()"
    }
    let err_arm = if op_is_stream {
      "  _ => raise self.api_error_from_stream_response(__sresp)"
    } else {
      "  _ => raise self.api_error_from_response(__resp)"
    }

    if success_resps.is_empty() {
      match default_resp {
        Some(dr) => {
          let (ret_ty, dec_expr) = build_arm_decode(dr, op_pascal + "Response")
          body_lines.push(
            "match \{status_expr} {\n  200..<400 => \{dec_expr}\n\{err_arm}\n}",
          )
          ret_ty
        }
        None => {
          body_lines.push("__resp")
          @doc.TypeExpr::qualified("runtime", "Response")
        }
      }
    } else if success_resps.length() == 1 {
      let r = success_resps[0]
      let (ret_ty, dec_expr) = build_arm_decode(r, op_pascal + "Response")
      let pat = status_match_pattern(r.status)
      body_lines.push(
        "match \{status_expr} {\n  \{pat} => \{dec_expr}\n\{err_arm}\n}",
      )
      ret_ty
    } else {
      // Multiple success status codes -> dedicated result enum
      let enum_name = aux_type_namer.unique_type(op_pascal + "Result")
      let var_namer = @name.Namer::new()
      let variants : Array[@doc.EnumVariant] = []
      let arms : Array[String] = []
      let mut debug_ok = true
      let mut eq_ok = true
      let mut cmp_ok = true
      for r in success_resps {
        let vname = var_namer.unique_type(status_variant_name(r.status))
        let pat = status_match_pattern(r.status)
        if r.body_kind is @ir.Stream(_) {
          debug_ok = false
        }
        if !self.response_body_can_eq(r) {
          eq_ok = false
        }
        if !self.response_body_can_compare(r) {
          cmp_ok = false
        }
        for h in r.headers {
          if !field_type_can_eq(h.type_, self.cfg, self.can_eq) {
            eq_ok = false
          }
          if !field_type_can_compare(h.type_, self.cfg, self.can_compare) {
            cmp_ok = false
          }
        }
        if !r.headers.is_empty() {
          let (wty, wdec) = build_arm_decode(r, op_pascal + vname + "Response")
          variants.push({
            name: vname,
            payload: [(None, wty)],
            doc: @doc.DocComment::new(r.docs),
          })
          arms.push("\{pat} => \{enum_name}::\{vname}(\{wdec})")
        } else {
          match self.response_body_type(r) {
            Some(_) => {
              let (bt, dec) = build_arm_decode(
                r,
                op_pascal + vname + "Response",
              )
              variants.push({
                name: vname,
                payload: [(None, bt)],
                doc: @doc.DocComment::new(r.docs),
              })
              arms.push("\{pat} => \{enum_name}::\{vname}(\{dec})")
            }
            None => {
              variants.push({
                name: vname,
                payload: [],
                doc: @doc.DocComment::new(r.docs),
              })
              let arm_expr = if op_is_stream {
                "{ __sresp.close(); \{enum_name}::\{vname} }"
              } else {
                "\{enum_name}::\{vname}"
              }
              arms.push("\{pat} => \{arm_expr}")
            }
          }
        }
      }
      let derives : Array[String] = []
      if debug_ok {
        derives.push("Debug")
      }
      if eq_ok {
        derives.push("Eq")
      }
      if cmp_ok {
        derives.push("Compare")
      }
      aux_file.push(
        @doc.enum_item(
          @doc.DocComment::new(["Success responses for `\{op.operation_id}`."]),
          {
            name: enum_name,
            type_params: [],
            vis: @doc.PubAll,
            variants,
            derives,
            non_exhaustive: false,
          },
        ),
      )
      arms.push(err_arm)
      body_lines.push("match \{status_expr} {\n" + arms.join("\n") + "\n}")
      @doc.Name(enum_name)
    }
  }

  let doc_lines : Array[String] = []
  for d in op.docs {
    doc_lines.push(d)
  }
  while !doc_lines.is_empty() &&
        doc_lines[doc_lines.length() - 1].trim().is_empty() {
    let _ = doc_lines.pop()
  }
  if !doc_lines.is_empty() {
    doc_lines.push("")
  }
  let dep_params : Array[String] = []
  for pair in bound_params {
    if pair.1.deprecated {
      dep_params.push("`\{pair.0}`")
    }
  }
  if !dep_params.is_empty() {
    let joined = dep_params.join(", ")
    doc_lines.push("Deprecated parameters: \{joined}.")
  }
  doc_lines.push(
    "`\{op.http_method.to_wire()} \{op.path}` (`\{op.operation_id}`).",
  )

  let type_params : Array[@doc.TypeParam] = if group_uses_transport {
    [
      @doc.TypeParam::bounded("T", [
        @doc.TypeExpr::qualified("runtime", "Transport"),
      ]),
    ]
  } else {
    [@doc.TypeParam::plain("T")]
  }

  let trait_method : @doc.TraitMethod = {
    name: method_name,
    type_params: [],
    params: trait_params,
    return_type: Some(return_ty),
    is_async: true,
    error: @doc.TypedRaise(@doc.Name(err_name)),
    has_default: false,
    attrs: deprecated_attrs(op.deprecated),
  }

  let impl_item = @doc.item(
    @doc.DocComment::new(doc_lines),
    @doc.Decl::Impl({
      vis: @doc.Pub,
      type_params,
      method_type_params: [],
      self_type: client_ty,
      trait_: @doc.Name(trait_name),
      method_name,
      params: fn_params,
      return_type: Some(return_ty),
      error: @doc.TypedRaise(@doc.Name(err_name)),
      body: body_lines.join("\n"),
    }),
  )
  (method_name, trait_method, impl_item)
}

///|
fn GenContext::emit_operation_files(
  self : GenContext,
  aux_type_namer : @name.Namer,
) -> (Array[GeneratedFile], Array[(String, String, Int32)]) raise @doc.CodegenError {
  let out : Array[GeneratedFile] = []
  let group_traits : Array[(String, String, Int32)] = []
  let file_namer = @name.Namer::new()

  for entry in self.groups {
    let (group_name, ops) = entry
    let base = if group_name == "" {
      "core"
    } else {
      @name.ident_snake(group_name)
    }
    let group_pascal = if group_name == "" {
      "Core"
    } else {
      @name.ident_pascal(group_name)
    }
    let trait_name = aux_type_namer.unique_type(group_pascal + "Client")
    let stem = file_namer.unique("ops_" + base)
    let file = @doc.SourceFile::with_header(self.header_lines())

    let group_uses_transport = ops.iter().any(op => !is_ws_operation(op))
    let trait_methods : Array[@doc.TraitMethod] = []
    let impl_items : Array[@doc.Item] = []
    let method_names : Array[String] = []
    for op in ops {
      let (mname, tm, imp) = self.build_operation(
        op, trait_name, group_uses_transport, file, aux_type_namer,
      )
      method_names.push(mname)
      trait_methods.push(tm)
      impl_items.push(imp)
    }

    let group_label = if group_name == "" { "core" } else { group_name }
    group_traits.push((group_label, trait_name, ops.length()))
    file.push(
      @doc.item(
        @doc.DocComment::new([
          "Operations in the `\{group_label}` group. Implement this trait to mock or wrap `\{self.cfg.client_name}`.",
        ]),
        @doc.Decl::Trait({
          name: trait_name,
          vis: @doc.PubOpen,
          supers: [],
          methods: trait_methods,
        }),
      ),
    )
    for it in impl_items {
      file.push(it)
    }
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Extend({
          vis: @doc.Pub,
          type_name: @doc.Name(self.cfg.client_name),
          trait_: @doc.Name(trait_name),
          methods: method_names,
        }),
      ),
    )
    out.push({ path: "\{stem}.mbt", content: @fmt.render_file(file), })
  }
  (out, group_traits)
}
