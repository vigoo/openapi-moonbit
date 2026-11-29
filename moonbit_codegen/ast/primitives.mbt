// Low-level syntax constructors (updated for moonbitlang/parser 0.4.9).

///|
pub fn dummy_loc() -> @basic.Location {
  {
    start: { fname: "", lnum: 0, bol: 0, cnum: 0, },
    end: { fname: "", lnum: 0, bol: 0, cnum: 0, },
  }
}

///|
fn[T] to_list(arr : Array[T]) -> @list.List[T] {
  @list.List(arr)
}

///|
fn binder(name : String) -> @syntax.Binder {
  @syntax.Binder::{ name, loc: dummy_loc(), }
}

///|
fn label(name : String) -> @syntax.Label {
  @syntax.Label::{ name, loc: dummy_loc(), }
}

///|
fn type_named(name : String) -> @syntax.Type raise @doc.CodegenError {
  require_type_ref_ident(name, "type name")
  @syntax.Type::Name(
    constr_id=@syntax.ConstrId::{
      id: @syntax.LongIdent::Ident(name~),
      loc: dummy_loc(),
    },
    tys=to_list([]),
    loc=dummy_loc(),
  )
}

///|
fn qualified_type(
  pkg : String,
  name : String,
) -> @syntax.Type raise @doc.CodegenError {
  require_pkg_ident(pkg, "package alias")
  require_type_ref_ident(name, "qualified type name")
  @syntax.Type::Name(
    constr_id=@syntax.ConstrId::{
      id: @syntax.LongIdent::Dot(pkg~, id=name),
      loc: dummy_loc(),
    },
    tys=to_list([]),
    loc=dummy_loc(),
  )
}

///|
fn type_expr_to_long_ident(
  te : @doc.TypeExpr,
  what : String,
) -> @syntax.LongIdent raise @doc.CodegenError {
  match te {
    @doc.Name(n) => {
      require_type_ref_ident(n, what)
      @syntax.LongIdent::Ident(name=n)
    }
    @doc.Qualified(pkg=pg, name=nm) => {
      require_pkg_ident(pg, "package alias")
      require_type_ref_ident(nm, what)
      @syntax.LongIdent::Dot(pkg=pg, id=nm)
    }
    _ =>
      raise @doc.CodegenError(
        "\{what} must be a simple or qualified name, got \{te_to_string(te)}",
      )
  }
}

///|
/// Type name reference for traits, extend targets, and method receivers.
fn type_expr_to_type_name(
  te : @doc.TypeExpr,
) -> @syntax.TypeName raise @doc.CodegenError {
  {
    name: type_expr_to_long_ident(te, "trait/reference type"),
    is_object: false,
    loc: dummy_loc(),
  }
}

///|
fn type_expr_to_constraint(
  te : @doc.TypeExpr,
) -> @syntax.TypeVarConstraint raise @doc.CodegenError {
  { trait_: type_expr_to_long_ident(te, "trait constraint"), loc: dummy_loc(), }
}

///|
fn te_to_string(te : @doc.TypeExpr) -> String {
  match te {
    @doc.Name(n) => n
    @doc.Qualified(pkg=pg, name=nm) => "@\{pg}.\{nm}"
    @doc.Option(t) => "\{te_to_string(t)}?"
    @doc.Applied(base~, args~) => {
      let parts : Array[String] = []
      for a in args {
        parts.push(te_to_string(a))
      }
      "\{te_to_string(base)}[\{parts.join(", ")}]"
    }
    @doc.Tuple(ts) => {
      let parts : Array[String] = []
      for t in ts {
        parts.push(te_to_string(t))
      }
      "(\{parts.join(", ")})"
    }
    @doc.Arrow(args~, ret~, ..) => {
      let parts : Array[String] = []
      for a in args {
        parts.push(te_to_string(a))
      }
      "(\{parts.join(", ")}) -> \{te_to_string(ret)}"
    }
    @doc.Object(inner) => "&\{te_to_string(inner)}"
    @doc.Raw(src) => src
  }
}

///|
fn type_expr_to_type(
  te : @doc.TypeExpr,
) -> @syntax.Type raise @doc.CodegenError {
  match te {
    @doc.Name(n) => type_named(n)
    @doc.Qualified(pkg=pg, name=nm) => qualified_type(pg, nm)
    @doc.Applied(base~, args~) => {
      if args.is_empty() {
        raise @doc.CodegenError(
          "applied type \"\{te_to_string(base)}\" must have at least one type argument",
        )
      }
      let tys : Array[@syntax.Type] = []
      for a in args {
        tys.push(type_expr_to_type(a))
      }
      let constr_id : @syntax.ConstrId = {
        id: type_expr_to_long_ident(base, "applied type base"),
        loc: dummy_loc(),
      }
      @syntax.Type::Name(constr_id~, tys=to_list(tys), loc=dummy_loc())
    }
    @doc.Option(inner) =>
      @syntax.Type::Option(
        ty=type_expr_to_type(inner),
        loc=dummy_loc(),
        question_loc=dummy_loc(),
      )
    @doc.Tuple(ts) => {
      if ts.length() < 2 {
        raise @doc.CodegenError(
          "tuple type must have at least two elements (got \{ts.length()})",
        )
      }
      let tys : Array[@syntax.Type] = []
      for t in ts {
        tys.push(type_expr_to_type(t))
      }
      @syntax.Type::Tuple(tys=to_list(tys), loc=dummy_loc())
    }
    @doc.Arrow(args~, ret~, error~, is_async~) => {
      let arg_tys : Array[@syntax.Type] = []
      for a in args {
        arg_tys.push(type_expr_to_type(a))
      }
      @syntax.Type::Arrow(
        args=to_list(arg_tys),
        res=type_expr_to_type(ret),
        err=error_type(error),
        is_async=if is_async { Some(dummy_loc()) } else { None },
        nocancel_=None,
        loc=dummy_loc(),
      )
    }
    @doc.Object(inner) =>
      @syntax.Type::Object({
        id: type_expr_to_long_ident(inner, "trait object"),
        loc: dummy_loc(),
      })
    @doc.Raw(src) => parse_type(src)
  }
}

///|
fn vis_to_syntax(v : @doc.Visibility) -> @syntax.Visibility {
  match v {
    @doc.Private => @syntax.Visibility::Default
    @doc.Priv => @syntax.Visibility::Priv(loc=dummy_loc())
    @doc.Pub => @syntax.Visibility::Pub(attr=None, loc=dummy_loc())
    @doc.PubAll => @syntax.Visibility::Pub(attr=Some("all"), loc=dummy_loc())
    @doc.PubOpen => @syntax.Visibility::Pub(attr=Some("open"), loc=dummy_loc())
    @doc.PubReadonly =>
      @syntax.Visibility::Pub(attr=Some("readonly"), loc=dummy_loc())
  }
}

///|
/// Doc comment to syntax. Normalizes `\r\n` and bare `\r` and splits on `\n`
/// so multiline upstream descriptions never emit unprefixed lines, trims
/// trailing whitespace, and omits a leading empty entry (the formatter emits `///|`).
fn doc_to_syntax(d : @doc.DocComment) -> @syntax.DocString {
  let content : Array[String] = []
  for raw_line in d.copy_lines() {
    let norm = raw_line
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\r", new="\n")
    for part in norm.split("\n") {
      let clean = part.to_owned().trim_end().to_owned()
      content.push(if clean == "" { "" } else { " " + clean })
    }
  }
  { content: to_list(content), loc: dummy_loc(), }
}

///|
fn check_balanced_attr_payload(
  name : String,
  p : String,
) -> Unit raise @doc.CodegenError {
  let mut depth : Int32 = 0
  let mut in_str = false
  let mut escaped = false
  for ch in p {
    if ch is ('\n' | '\r') {
      raise @doc.CodegenError(
        "attribute payload for #\{name} must not contain newlines",
      )
    }
    if in_str {
      if escaped {
        escaped = false
      } else if ch == '\\' {
        escaped = true
      } else if ch == '"' {
        in_str = false
      }
      continue
    }
    if ch == '"' {
      in_str = true
    } else if ch == '(' {
      depth += 1
    } else if ch == ')' {
      depth -= 1
      if depth < 0 {
        raise @doc.CodegenError(
          "unbalanced ')' in attribute payload for #\{name}: \"\{p}\"",
        )
      }
    }
  }
  if in_str || depth != 0 {
    raise @doc.CodegenError(
      "unbalanced attribute payload for #\{name}: \"\{p}\"",
    )
  }
}

///|
/// Attribute to syntax. `Attribute::new(loc~, (name, payload?, suffix))`
/// builds raw = "#" + name + ("." + payload when Some) + suffix, so the
/// payload travels as the parenthesised suffix. Validates attribute syntax
/// (balanced parens/strings, no newlines) so malformed/injected payloads fail fast.
fn attr_to_syntax(
  a : @doc.Attribute,
) -> @attribute.Attribute raise @doc.CodegenError {
  require_attr_name(a.name)
  let suffix = match a.payload {
    Some(p) => {
      check_balanced_attr_payload(a.name, p)
      "(" + p + ")"
    }
    None => ""
  }
  @attribute.Attribute::new(loc=dummy_loc(), (a.name, None, suffix))
}

///|
fn attrs_to_syntax(
  attrs : Array[@doc.Attribute],
) -> @list.List[@attribute.Attribute] raise @doc.CodegenError {
  let out : Array[@attribute.Attribute] = []
  for a in attrs {
    out.push(attr_to_syntax(a))
  }
  to_list(out)
}

///|
/// Binder for type declarations (struct/enum/alias/newtype/abstract type params).
fn type_decl_binder(
  name : String,
) -> @syntax.TypeDeclBinder raise @doc.CodegenError {
  require_type_ident(name, "type parameter")
  { name: Some(name), loc: dummy_loc(), }
}

///|
fn type_decl_binders(
  names : Array[String],
) -> @list.List[@syntax.TypeDeclBinder] raise @doc.CodegenError {
  let out : Array[@syntax.TypeDeclBinder] = []
  for n in names {
    out.push(type_decl_binder(n))
  }
  to_list(out)
}

///|
/// Binder for function / impl / trait-method quantifiers (`[T : Trait]`).
fn type_var_binder(
  tp : @doc.TypeParam,
) -> @syntax.TypeVarBinder raise @doc.CodegenError {
  require_type_ident(tp.name, "type parameter")
  let constraints : Array[@syntax.TypeVarConstraint] = []
  for c in tp.constraints {
    constraints.push(type_expr_to_constraint(c))
  }
  { name: tp.name, name_loc: dummy_loc(), constraints: to_list(constraints), }
}

///|
fn type_var_binders(
  tps : Array[@doc.TypeParam],
) -> @list.List[@syntax.TypeVarBinder] raise @doc.CodegenError {
  let out : Array[@syntax.TypeVarBinder] = []
  for tp in tps {
    out.push(type_var_binder(tp))
  }
  to_list(out)
}

///|
fn opt_type(ty : @doc.TypeExpr?) -> @syntax.Type? raise @doc.CodegenError {
  match ty {
    Some(t) => Some(type_expr_to_type(t))
    None => None
  }
}

///|
fn param_to_syntax(
  p : @doc.FnParam,
) -> @syntax.Parameter raise @doc.CodegenError {
  let ty = opt_type(p.ty)
  match p.kind {
    @doc.DiscardPositional =>
      @syntax.Parameter::DiscardPositional(ty~, loc=dummy_loc())
    @doc.Positional => {
      require_param_ident(p.name, "parameter name")
      @syntax.Parameter::Positional(binder=binder(p.name), ty~)
    }
    @doc.Labelled => {
      require_param_ident(p.name, "parameter name")
      @syntax.Parameter::Labelled(binder=binder(p.name), ty~)
    }
    @doc.QuestionOptional => {
      require_param_ident(p.name, "parameter name")
      @syntax.Parameter::QuestionOptional(binder=binder(p.name), ty~)
    }
    @doc.Default(src) => {
      require_param_ident(p.name, "parameter name")
      @syntax.Parameter::Optional(
        binder=binder(p.name),
        default=parse_expr(src),
        ty~,
      )
    }
  }
}

///|
fn params_to_syntax(
  params : Array[@doc.FnParam],
) -> @list.List[@syntax.Parameter] raise @doc.CodegenError {
  let out : Array[@syntax.Parameter] = []
  for p in params {
    out.push(param_to_syntax(p))
  }
  to_list(out)
}

///|
fn error_type(
  error : @doc.ErrorSpec,
) -> @syntax.ErrorType raise @doc.CodegenError {
  match error {
    @doc.NoRaise => @syntax.ErrorType::NoErrorType
    @doc.DefaultRaise => @syntax.ErrorType::DefaultErrorType(loc=dummy_loc())
    @doc.TypedRaise(ty) =>
      @syntax.ErrorType::ErrorType(ty=type_expr_to_type(ty))
    @doc.ExplicitNoraise => @syntax.ErrorType::Noraise(loc=dummy_loc())
  }
}

///|
/// Escape a MoonBit string literal's interior characters (for `test "..."`),
/// including all ASCII control characters (`< 0x20` and `0x7F`).
fn escape_string_literal(s : String) -> String {
  let out = StringBuilder(capacity=s.length())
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
  out.to_string()
}

///|
/// Validate a type-position declaration identifier (struct/enum/suberror/
/// newtype/abstract/alias/trait/variant/type-param names): valid shape,
/// `[A-Z]` start (MoonBit `UIDENT`), not a keyword (including `Self`).
fn require_type_ident(
  name : String,
  what : String,
) -> Unit raise @doc.CodegenError {
  check_ident_shape(name, what)
  if !(name[0] is ('A'..<='Z')) {
    raise @doc.CodegenError(
      "\{what} \"\{name}\" must start with an uppercase letter (MoonBit type names)",
    )
  }
  if @name.is_keyword(name) {
    raise @doc.CodegenError(
      "\{what} \"\{name}\" is a reserved word; rename it (e.g. via name.ident_pascal)",
    )
  }
}

///|
/// Validate a type reference identifier: like `require_type_ident`, except
/// `Self` is permitted as a type reference inside traits/impls/methods.
fn require_type_ref_ident(
  name : String,
  what : String,
) -> Unit raise @doc.CodegenError {
  if name == "Self" {
    return
  }
  require_type_ident(name, what)
}

///|
/// Parameter identifiers follow value rules but may be `self` — the required
/// receiver name in trait methods and impls.
fn require_param_ident(
  name : String,
  what : String,
) -> Unit raise @doc.CodegenError {
  if name == "self" {
    return
  }
  require_value_ident(name, what)
}

///|
/// Validate a value-position identifier (fields, functions, methods, params,
/// lets, variant labels): valid shape, lowercase or `_` start, not a keyword.
fn require_value_ident(
  name : String,
  what : String,
) -> Unit raise @doc.CodegenError {
  check_ident_shape(name, what)
  if name[0] is ('A'..<='Z') {
    raise @doc.CodegenError(
      "\{what} \"\{name}\" must start with a lowercase letter (MoonBit value names)",
    )
  }
  if @name.is_keyword(name) {
    raise @doc.CodegenError(
      "\{what} \"\{name}\" is a reserved word; rename it (e.g. via name.ident_snake)",
    )
  }
}

///|
/// Validate a package alias identifier (`@pkg` without the leading `@`).
/// Matches MoonBit's lexer (`@[a-zA-Z_][a-zA-Z0-9_-]*(/[a-zA-Z_][a-zA-Z0-9_-]*)*`):
/// keywords such as `@async` and `@test` and non-leading hyphens such as
/// `@async-core` are valid package qualifiers in MoonBit.
fn require_pkg_ident(
  name : String,
  what : String,
) -> Unit raise @doc.CodegenError {
  if name == "" {
    raise @doc.CodegenError("\{what} must not be empty")
  }
  // Package paths in `@a/b.T` may contain `/`; validate each segment.
  for seg in name.split("/") {
    let s = seg.to_owned()
    if s == "" {
      raise @doc.CodegenError("\{what} \"\{name}\" contains an empty segment")
    }
    let mut first = true
    for ch in s {
      let is_alpha = ch is ('A'..<='Z' | 'a'..<='z' | '_')
      let is_digit_or_hyphen = ch is ('0'..<='9' | '-')
      if !(is_alpha || (is_digit_or_hyphen && !first)) {
        raise @doc.CodegenError(
          "\{what} \"\{name}\" segment \"\{s}\" contains invalid character '\{ch}'",
        )
      }
      first = false
    }
    if s[0] is ('A'..<='Z') {
      raise @doc.CodegenError(
        "\{what} \"\{name}\" segment \"\{s}\" must start with a lowercase letter",
      )
    }
  }
}

///|
fn require_attr_name(name : String) -> Unit raise @doc.CodegenError {
  if name == "" {
    raise @doc.CodegenError("attribute name must not be empty")
  }
  for seg in name.split(".") {
    let s = seg.to_owned()
    if s == "" {
      raise @doc.CodegenError("attribute name \"\{name}\" is not valid")
    }
    let mut first = true
    for ch in s {
      let ok = if first {
        ch is ('a'..<='z' | '_')
      } else {
        ch is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_')
      }
      if !ok {
        raise @doc.CodegenError("attribute name \"\{name}\" is not valid")
      }
      first = false
    }
  }
}

///|
fn check_ident_shape(
  name : String,
  what : String,
) -> Unit raise @doc.CodegenError {
  if name == "" {
    raise @doc.CodegenError("\{what} must not be empty")
  }
  let mut first = true
  for ch in name {
    let is_alpha = ch is ('A'..<='Z' | 'a'..<='z' | '_')
    let is_digit = ch is ('0'..<='9')
    let ok = is_alpha || (is_digit && !first)
    if !ok {
      raise @doc.CodegenError(
        "\{what} \"\{name}\" is not a valid MoonBit identifier",
      )
    }
    first = false
  }
}
