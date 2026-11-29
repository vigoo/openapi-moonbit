// doc model -> syntax node conversion (implements spec.mbt).

///|
pub fn parse_source(
  src : String,
) -> Array[@syntax.Impl] raise @doc.CodegenError {
  let (parsed, reports) = @parser.parse_string(src)
  if reports.length() > 0 {
    let msgs : Array[String] = []
    for r in reports {
      msgs.push(r.msg)
    }
    raise @doc.CodegenError("parse failed: \{msgs.join("; ")}")
  }
  let impls : Array[@syntax.Impl] = []
  parsed.each(fn(i) { impls.push(i) })
  impls
}

///|
pub fn parse_body_expr(src : String) -> @syntax.Expr raise @doc.CodegenError {
  let impls = parse_source("fn __codegen_body__() -> Unit {\n\{src}\n}")
  guard impls.length() == 1 else {
    raise @doc.CodegenError("body parse yielded \{impls.length()} items")
  }
  guard impls[0] is @syntax.Impl::TopFuncDef(decl_body=body, ..) else {
    raise @doc.CodegenError("body parse did not yield a function")
  }
  guard body is @syntax.DeclBody::DeclBody(expr~) else {
    raise @doc.CodegenError("body parse yielded a stub declaration")
  }
  expr
}

///|
/// Parse a single expression (for `let` RHS and defaulted parameters).
pub fn parse_expr(src : String) -> @syntax.Expr raise @doc.CodegenError {
  let impls = parse_source("let __codegen_expr__ = \{src}")
  guard impls.length() == 1 else {
    raise @doc.CodegenError("expression parse yielded \{impls.length()} items")
  }
  guard impls[0] is @syntax.Impl::TopLetDef(expr~, ..) else {
    raise @doc.CodegenError("expression parse did not yield a let expression")
  }
  expr
}

///|
pub fn parse_type(src : String) -> @syntax.Type raise @doc.CodegenError {
  if src.trim().is_empty() {
    raise @doc.CodegenError("type expression must not be empty")
  }
  let impls = parse_source(
    "type CodegenType__ = \{src}\ntype CodegenSentinel__ = Unit",
  )
  guard impls.length() == 2 else {
    raise @doc.CodegenError(
      "type parse yielded \{impls.length() - 1} items (expected 1)",
    )
  }
  guard impls[1] is @syntax.Impl::TopTypeDef(sent) &&
    sent.tycon == "CodegenSentinel__" else {
    raise @doc.CodegenError("type expression contained trailing syntax")
  }
  guard impls[0] is @syntax.Impl::TopTypeDef(td) && td.tycon == "CodegenType__" else {
    raise @doc.CodegenError("type parse did not yield a type alias")
  }
  match td.components {
    @syntax.TypeDesc::Alias(t) => t
    _ => raise @doc.CodegenError("type parse did not yield a type expression")
  }
}

///|
/// Validate each trait name in `#derive(...)`: must be a valid `UIDENT` or
/// `@pkg.UIDENT` (e.g. `Debug`, `@json.ToJson`).
fn validate_derive_trait(trait_name : String) -> Unit raise @doc.CodegenError {
  if trait_name.has_prefix("@") {
    let rest = trait_name[1:].to_owned()
    match rest.find(".") {
      Some(dot) => {
        let pkg = rest[:dot].to_owned()
        let name = rest[dot + 1:].to_owned()
        require_pkg_ident(pkg, "derive trait package")
        require_type_ident(name, "derive trait name")
      }
      None =>
        raise @doc.CodegenError(
          "invalid qualified derive trait \"\{trait_name}\"",
        )
    }
  } else {
    require_type_ident(trait_name, "derive trait name")
  }
}

///|
/// Merge item attributes with synthesized `#derive(...)`. Raises if both
/// `Item.attrs` already carries `#derive` and `derives` is non-empty.
fn attrs_with_derives(
  base : Array[@doc.Attribute],
  derives : Array[String],
) -> Array[@doc.Attribute] raise @doc.CodegenError {
  for t in derives {
    validate_derive_trait(t)
  }
  let attrs = base.copy()
  let mut has_derive = false
  for a in attrs {
    if a.name == "derive" {
      has_derive = true
      break
    }
  }
  if has_derive && !derives.is_empty() {
    raise @doc.CodegenError(
      "conflicting #derive attribute: specify either Item.attrs #derive or decl.derives, not both",
    )
  }
  if !has_derive {
    match @doc.Attribute::derive_from(derives) {
      Some(a) => attrs.push(a)
      None => ()
    }
  }
  attrs
}

///|
pub fn item_to_impl(item : @doc.Item) -> @syntax.Impl raise @doc.CodegenError {
  let item_attrs = item.copy_attrs()
  match item.decl {
    @doc.Decl::Raw(_) =>
      raise @doc.CodegenError(
        "Raw items go through file_to_impls (they may expand to several nodes)",
      )
    @doc.Decl::Struct(d) => {
      require_type_ident(d.name, "struct name")
      let attrs = attrs_with_derives(item_attrs, d.derives)
      let fields : Array[@syntax.FieldDecl] = []
      for f in d.fields {
        fields.push(field_to_syntax(f))
      }
      typedef_impl(
        d.name,
        type_decl_binders(d.type_params),
        @syntax.TypeDesc::Record(fields=to_list(fields), constr_decl=None),
        d.vis,
        attrs_to_syntax(attrs),
        doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Enum(d) => {
      require_type_ident(d.name, "enum name")
      let attrs = attrs_with_derives(item_attrs, d.derives)
      if d.non_exhaustive &&
        !attrs.iter().any(fn(a) { a.name == "non_exhaustive" }) {
        attrs.push(@doc.Attribute::bare("non_exhaustive"))
      }
      let variants : Array[@syntax.ConstrDecl] = []
      for v in d.variants {
        variants.push(variant_to_syntax(v))
      }
      typedef_impl(
        d.name,
        type_decl_binders(d.type_params),
        @syntax.TypeDesc::Variant(to_list(variants)),
        d.vis,
        attrs_to_syntax(attrs),
        doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Suberror(d) => {
      require_type_ident(d.name, "suberror name")
      let attrs = attrs_with_derives(item_attrs, d.derives)
      let exc = if d.variants.is_empty() {
        @syntax.ExceptionDecl::NoPayload
      } else {
        let variants : Array[@syntax.ConstrDecl] = []
        for v in d.variants {
          variants.push(variant_to_syntax(v))
        }
        @syntax.ExceptionDecl::EnumPayload(to_list(variants))
      }
      typedef_impl(
        d.name,
        to_list([]),
        @syntax.TypeDesc::Error(exc),
        d.vis,
        attrs_to_syntax(attrs),
        doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Newtype(d) => {
      require_type_ident(d.name, "newtype name")
      if d.fields.is_empty() {
        raise @doc.CodegenError(
          "newtype \"\{d.name}\" must have at least one field",
        )
      }
      let attrs = attrs_with_derives(item_attrs, d.derives)
      let field_tys : Array[@syntax.Type] = []
      for ty in d.fields {
        field_tys.push(type_expr_to_type(ty))
      }
      typedef_impl(
        d.name,
        type_decl_binders(d.type_params),
        @syntax.TypeDesc::TupleStruct(to_list(field_tys)),
        d.vis,
        attrs_to_syntax(attrs),
        doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::AbstractType(d) => {
      require_type_ident(d.name, "abstract type name")
      typedef_impl(
        d.name,
        type_decl_binders(d.type_params),
        @syntax.TypeDesc::Abstract,
        d.vis,
        attrs_to_syntax(item_attrs),
        doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Alias(d) => {
      require_type_ident(d.name, "alias name")
      typedef_impl(
        d.name,
        type_decl_binders(d.type_params),
        @syntax.TypeDesc::Alias(type_expr_to_type(d.target)),
        d.vis,
        attrs_to_syntax(item_attrs),
        doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Trait(d) => {
      require_type_ident(d.name, "trait name")
      let supers : Array[@syntax.TypeVarConstraint] = []
      for s in d.supers {
        supers.push(type_expr_to_constraint(s))
      }
      let methods : Array[@syntax.TraitMethodDecl] = []
      for m in d.methods {
        require_value_ident(m.name, "trait method name")
        methods.push({
          name: binder(m.name),
          is_async: if m.is_async {
            Some(dummy_loc())
          } else {
            None
          },
          quantifiers: type_var_binders(m.type_params),
          params: params_to_syntax(m.params),
          return_type: opt_type(m.return_type),
          error_type: error_type(m.error),
          nocancel_: None,
          has_default: if m.has_default {
            Some(dummy_loc())
          } else {
            None
          },
          attrs: attrs_to_syntax(m.attrs),
          loc: dummy_loc(),
        })
      }
      @syntax.Impl::TopTrait({
        name: binder(d.name),
        supers: to_list(supers),
        methods: to_list(methods),
        vis: vis_to_syntax(d.vis),
        loc: dummy_loc(),
        attrs: attrs_to_syntax(item_attrs),
        doc: doc_to_syntax(item.doc),
        is_declare: false,
      })
    }
    @doc.Decl::Impl(d) => {
      require_value_ident(d.method_name, "impl method name")
      let trait_name = type_expr_to_type_name(d.trait_)
      @syntax.Impl::TopImpl(
        self_ty=Some(type_expr_to_type(d.self_type)),
        trait_=trait_name,
        method_name=binder(d.method_name),
        quantifiers=type_var_binders(d.type_params),
        method_quantifiers=type_var_binders(d.method_type_params),
        params=params_to_syntax(d.params),
        ret_ty=opt_type(d.return_type),
        err_ty=error_type(d.error),
        nocancel_=None,
        body=@syntax.DeclBody::DeclBody(expr=parse_body_expr(d.body)),
        vis=vis_to_syntax(d.vis),
        loc=dummy_loc(),
        attrs=attrs_to_syntax(item_attrs),
        doc=doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Extend(d) => {
      if d.methods.is_empty() {
        raise @doc.CodegenError(
          "extend declaration must list at least one method",
        )
      }
      let names : Array[@syntax.AliasTarget] = []
      for m in d.methods {
        require_value_ident(m, "extend method name")
        names.push({ binder: binder(m), target: None, })
      }
      @syntax.Impl::TopExtend(
        type_name=type_expr_to_type_name(d.type_name),
        trait_=type_expr_to_type_name(d.trait_),
        names=to_list(names),
        vis=vis_to_syntax(d.vis),
        attrs=attrs_to_syntax(item_attrs),
        loc=dummy_loc(),
        doc=doc_to_syntax(item.doc),
      )
    }
    @doc.Decl::Fn(d) => {
      match d.self_type {
        Some(t) => require_type_ident(t, "method receiver type")
        None =>
          if (d.name == "init" || d.name == "main") && !(d.vis is @doc.Private) {
            raise @doc.CodegenError(
              "top-level `\{d.name}` must not have a visibility modifier",
            )
          }
      }
      require_value_ident(d.name, "function name")
      let fun_decl : @syntax.FunDecl = {
        type_name: match d.self_type {
          Some(t) =>
            Some(@syntax.TypeName::{
              name: @syntax.LongIdent::Ident(name=t),
              is_object: false,
              loc: dummy_loc(),
            })
          None => None
        },
        name: binder(d.name),
        is_async: if d.is_async {
          Some(dummy_loc())
        } else {
          None
        },
        decl_params: Some(params_to_syntax(d.params)),
        params_loc: dummy_loc(),
        quantifiers: type_var_binders(d.type_params),
        return_type: opt_type(d.return_type),
        error_type: error_type(d.error),
        nocancel_: None,
        vis: vis_to_syntax(d.vis),
        attrs: attrs_to_syntax(item_attrs),
        doc: doc_to_syntax(item.doc),
        loc: dummy_loc(),
      }
      @syntax.Impl::TopFuncDef(
        fun_decl~,
        decl_body=@syntax.DeclBody::DeclBody(expr=parse_body_expr(d.body)),
        where_clause=None,
        loc=dummy_loc(),
      )
    }
    @doc.Decl::Let(d) => {
      if d.is_const {
        require_type_ident(d.name, "const name")
      } else {
        require_value_ident(d.name, "let name")
      }
      @syntax.Impl::TopLetDef(
        binder=binder(d.name),
        ty=opt_type(d.ty),
        expr=parse_expr(d.value),
        vis=vis_to_syntax(d.vis),
        is_constant=d.is_const,
        loc=dummy_loc(),
        attrs=attrs_to_syntax(item_attrs),
        doc=doc_to_syntax(item.doc),
        is_declare=false,
      )
    }
    @doc.Decl::Test(d) =>
      @syntax.Impl::TopTest(
        expr=parse_body_expr(d.body),
        name=match d.name {
          Some(n) => Some((escape_string_literal(n), dummy_loc()))
          None => None
        },
        params=None,
        is_async=if d.is_async { Some(dummy_loc()) } else { None },
        loc=dummy_loc(),
        attrs=attrs_to_syntax(item_attrs),
        doc=doc_to_syntax(item.doc),
      )
    @doc.Decl::Using(d) => {
      require_pkg_ident(d.pkg, "using package")
      if d.entries.is_empty() {
        raise @doc.CodegenError(
          "using declaration must list at least one entry",
        )
      }
      let entries : Array[(@syntax.AliasTarget, @syntax.UsingKind)] = []
      for entry in d.entries {
        entries.push(using_entry(entry))
      }
      @syntax.Impl::TopUsing(
        pkg=label(d.pkg),
        names=to_list(entries),
        vis=vis_to_syntax(d.vis),
        attrs=attrs_to_syntax(item_attrs),
        loc=dummy_loc(),
        doc=doc_to_syntax(item.doc),
      )
    }
  }
}

///|
/// `"name"` -> value, `"type Name"` -> type, `"trait Name"` -> trait.
fn using_entry(
  entry : String,
) -> (@syntax.AliasTarget, @syntax.UsingKind) raise @doc.CodegenError {
  if entry.has_prefix("type ") {
    let n = entry[5:].to_owned()
    require_type_ident(n, "using type entry")
    ({ binder: binder(n), target: None, }, @syntax.UsingKind::Type)
  } else if entry.has_prefix("trait ") {
    let n = entry[6:].to_owned()
    require_type_ident(n, "using trait entry")
    ({ binder: binder(n), target: None, }, @syntax.UsingKind::Trait)
  } else {
    require_value_ident(entry, "using value entry")
    ({ binder: binder(entry), target: None, }, @syntax.UsingKind::Value)
  }
}

///|
fn field_to_syntax(
  f : @doc.StructField,
) -> @syntax.FieldDecl raise @doc.CodegenError {
  require_value_ident(f.name, "field name")
  {
    name: @syntax.FieldName::{ label: f.name, loc: dummy_loc(), },
    ty: type_expr_to_type(f.ty),
    mut_: f.mut_,
    vis: vis_to_syntax(f.vis),
    loc: dummy_loc(),
    attrs: attrs_to_syntax(f.attrs),
    doc: doc_to_syntax(f.doc),
  }
}

///|
fn variant_to_syntax(
  v : @doc.EnumVariant,
) -> @syntax.ConstrDecl raise @doc.CodegenError {
  require_type_ident(v.name, "enum variant name")
  let args : Array[@syntax.ConstrParam] = []
  for arg in v.payload {
    let (lbl, ty) = arg
    let parsed_label = match lbl {
      Some(l) => {
        require_value_ident(l, "variant payload label")
        Some(label(l))
      }
      None => None
    }
    args.push({ ty: type_expr_to_type(ty), mut_: false, label: parsed_label, })
  }
  {
    name: @syntax.ConstrName::{ name: v.name, loc: dummy_loc(), },
    args: if args.is_empty() {
      None
    } else {
      Some(to_list(args))
    },
    tag: None,
    loc: dummy_loc(),
    attrs: to_list([]),
    doc: doc_to_syntax(v.doc),
  }
}

///|
fn typedef_impl(
  name : String,
  type_params : @list.List[@syntax.TypeDeclBinder],
  components : @syntax.TypeDesc,
  vis : @doc.Visibility,
  attrs : @list.List[@attribute.Attribute],
  doc : @syntax.DocString,
) -> @syntax.Impl {
  @syntax.Impl::TopTypeDef({
    tycon: name,
    tycon_loc: dummy_loc(),
    params: type_params,
    components,
    attrs,
    doc,
    type_vis: vis_to_syntax(vis),
    deriving: to_list([]),
    loc: dummy_loc(),
    is_declare: false,
  })
}

///|
/// Strip the leading `""` entry that `moonbitlang/parser` puts into `DocString`
/// for the `///|` delimiter, so re-formatting parsed `Impl`s through
/// `parser/fmt` does not grow doc comments by an extra `///` per pass.
fn normalize_parsed_doc(doc : @syntax.DocString) -> @syntax.DocString {
  match doc.content {
    More(head, tail~) =>
      if head == "" || head == "|" {
        { content: tail, loc: doc.loc, }
      } else {
        doc
      }
    Empty => doc
  }
}

///|
fn normalize_parsed_impl(node : @syntax.Impl) -> @syntax.Impl {
  match node {
    @syntax.Impl::TopTypeDef(td) => {
      td.doc = normalize_parsed_doc(td.doc)
      @syntax.Impl::TopTypeDef(td)
    }
    @syntax.Impl::TopFuncDef(fun_decl~, decl_body~, where_clause~, loc~) => {
      fun_decl.doc = normalize_parsed_doc(fun_decl.doc)
      @syntax.Impl::TopFuncDef(fun_decl~, decl_body~, where_clause~, loc~)
    }
    @syntax.Impl::TopTrait(tr) => {
      tr.doc = normalize_parsed_doc(tr.doc)
      @syntax.Impl::TopTrait(tr)
    }
    @syntax.Impl::TopLetDef(
      binder~,
      ty~,
      expr~,
      vis~,
      is_constant~,
      loc~,
      attrs~,
      doc~,
      is_declare~,
    ) =>
      @syntax.Impl::TopLetDef(
        binder~,
        ty~,
        expr~,
        vis~,
        is_constant~,
        loc~,
        attrs~,
        doc=normalize_parsed_doc(doc),
        is_declare~,
      )
    @syntax.Impl::TopImpl(
      self_ty~,
      trait_~,
      method_name~,
      quantifiers~,
      method_quantifiers~,
      params~,
      ret_ty~,
      err_ty~,
      nocancel_~,
      body~,
      vis~,
      loc~,
      attrs~,
      doc~,
    ) =>
      @syntax.Impl::TopImpl(
        self_ty~,
        trait_~,
        method_name~,
        quantifiers~,
        method_quantifiers~,
        params~,
        ret_ty~,
        err_ty~,
        nocancel_~,
        body~,
        vis~,
        loc~,
        attrs~,
        doc=normalize_parsed_doc(doc),
      )
    @syntax.Impl::TopExtend(
      type_name~,
      trait_~,
      names~,
      vis~,
      attrs~,
      loc~,
      doc~,
    ) =>
      @syntax.Impl::TopExtend(
        type_name~,
        trait_~,
        names~,
        vis~,
        attrs~,
        loc~,
        doc=normalize_parsed_doc(doc),
      )
    @syntax.Impl::TopUsing(pkg~, names~, vis~, attrs~, loc~, doc~) =>
      @syntax.Impl::TopUsing(
        pkg~,
        names~,
        vis~,
        attrs~,
        loc~,
        doc=normalize_parsed_doc(doc),
      )
    @syntax.Impl::TopTest(expr~, name~, params~, is_async~, loc~, attrs~, doc~) =>
      @syntax.Impl::TopTest(
        expr~,
        name~,
        params~,
        is_async~,
        loc~,
        attrs~,
        doc=normalize_parsed_doc(doc),
      )
    other => other
  }
}

///|
pub fn file_to_impls(
  file : @doc.SourceFile,
) -> Array[@syntax.Impl] raise @doc.CodegenError {
  let impls : Array[@syntax.Impl] = []
  for item in file.copy_items() {
    match item.decl {
      @doc.Decl::Raw(src) =>
        for parsed in parse_source(src) {
          impls.push(normalize_parsed_impl(parsed))
        }
      _ => impls.push(item_to_impl(item))
    }
  }
  impls
}

///|
/// Parse source and normalize parsed doc-comment delimiters for idempotent
/// re-formatting through `moonbitlang/parser/fmt`.
pub fn parse_source_normalized(
  src : String,
) -> Array[@syntax.Impl] raise @doc.CodegenError {
  parse_source(src).map(normalize_parsed_impl)
}
