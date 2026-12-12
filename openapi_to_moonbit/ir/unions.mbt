// Tagged unions (Encoding A: discriminator + mapping; Encoding B: inline
// single-valued enum tag), `[X, null]` unions, and untagged structural unions.

///|
priv struct MemberTag {
  tag_property : String
  tag_value : String
  /// Non-tag allOf `$ref` payload component names.
  payload_refs : Array[String]
  /// Whether any inline non-tag properties exist on the member/wrapper.
  has_inline_payload_fields : Bool
}

///|
/// Find a required property whose schema is a single-valued string enum or
/// OpenAPI 3.1 `const` string. Returns `None` if zero or >1 candidates exist.
fn single_enum_property_model(schema : @spec.Schema) -> (String, String)? {
  let mut found : (String, String)? = None
  for entry in schema.properties {
    let (prop_name, prop_ref) = entry
    if !schema.required.contains(prop_name) {
      continue
    }
    match prop_ref {
      @spec.Item(prop_schema) => {
        let single_val : String? = match prop_schema.const_ {
          Some(@spec.Str(tag_value)) => Some(tag_value)
          _ =>
            match prop_schema.enum_ {
              Some(values) if values.length() == 1 =>
                match (values[0], prop_schema.type_) {
                  (@spec.Str(tag_value), Some("string") | None) =>
                    Some(tag_value)
                  _ => None
                }
              _ => None
            }
        }
        match single_val {
          Some(tag_value) =>
            match found {
              None => found = Some((prop_name, tag_value))
              Some(_) => return None
            }
          None => ()
        }
      }
      @spec.Ref(_) => ()
    }
  }
  found
}

///|
/// True if a schema object has properties other than `tag_property`.
fn has_non_tag_properties(schema : @spec.Schema, tag_property : String) -> Bool {
  for entry in schema.properties {
    if entry.0 != tag_property {
      return true
    }
  }
  false
}

///|
/// Extract tag property, tag value, `$ref` payload components, and inline
/// payload presence from a decoded `@spec.Schema` (either `allOf` wrapper or
/// plain object).
fn member_tag_model(schema : @spec.Schema) -> MemberTag? {
  // Case 1: allOf [tag-enum obj, $ref payload / extra inline props...]
  match schema.all_of {
    Some(all_of_members) => {
      let mut tag_property : String? = None
      let mut tag_value : String? = None
      let payload_refs : Array[String] = []
      let inline_items : Array[@spec.Schema] = []
      for branch in all_of_members {
        match branch {
          @spec.Item(sub) => {
            inline_items.push(sub)
            match single_enum_property_model(sub) {
              Some((prop, value)) => {
                tag_property = Some(prop)
                tag_value = Some(value)
              }
              None => ()
            }
          }
          @spec.Ref(target) =>
            match ref_component(target.ref_) {
              Some(component) => payload_refs.push(component)
              None => ()
            }
        }
      }
      match (tag_property, tag_value) {
        (Some(prop), Some(value)) => {
          let mut has_inline = has_non_tag_properties(schema, prop)
          for item in inline_items {
            if has_non_tag_properties(item, prop) {
              has_inline = true
            }
          }
          return Some({
            tag_property: prop,
            tag_value: value,
            payload_refs,
            has_inline_payload_fields: has_inline,
          })
        }
        _ => ()
      }
    }
    None => ()
  }
  // Case 2: direct single-valued enum property on plain object
  match single_enum_property_model(schema) {
    Some((prop, value)) =>
      Some({
        tag_property: prop,
        tag_value: value,
        payload_refs: [],
        has_inline_payload_fields: has_non_tag_properties(schema, prop),
      })
    None => None
  }
}

///|
/// True if a `@spec.RefOr[@spec.Schema]` represents JSON `null`:
/// `{ enum: [null] }`, `{ type: "null" }`, `{ type: ["null"] }`, or `{ const: null }`.
fn is_null_one_of_member(branch : @spec.RefOr[@spec.Schema]) -> Bool {
  match branch {
    @spec.Item(item) => {
      if item.type_ == Some("null") && item.types.length() <= 1 {
        return true
      }
      if item.const_ is Some(@spec.Null) {
        return true
      }
      match item.enum_ {
        Some(values) => values.length() == 1 && values[0] is @spec.Null
        None => false
      }
    }
    @spec.Ref(_) => false
  }
}

///|
/// If `members` is a 2-element `[X, null]` / `[null, X]` oneOf, return `Some(X)`.
fn unwrap_nullable_one_of(
  members : Array[@spec.RefOr[@spec.Schema]],
) -> @spec.RefOr[@spec.Schema]? {
  if members.length() != 2 {
    return None
  }
  if is_null_one_of_member(members[0]) && !is_null_one_of_member(members[1]) {
    Some(members[1])
  } else if is_null_one_of_member(members[1]) &&
    !is_null_one_of_member(members[0]) {
    Some(members[0])
  } else {
    None
  }
}

///|
/// True when a component schema is an empty placeholder object (`Empty`,
/// `ApiPredicateTrue`, etc.): `type: object`, no properties, no
/// `additionalProperties`, no combinators. Such payloads collapse to `Unit`
/// variants in tagged unions.
fn IrBuilder::is_empty_object_component(
  self : IrBuilder,
  component : String,
) -> Bool {
  match self.lookup_component_schema(component) {
    Some(s) =>
      (s.type_ is Some("object") || s.type_ is None) &&
      s.properties.is_empty() &&
      s.additional_properties is None &&
      s.all_of is None &&
      s.one_of is None &&
      s.any_of is None &&
      s.enum_ is None
    None => false
  }
}

///|
/// Extract a single string literal (`const` or 1-element string `enum`) from
/// a named property `disc_prop` on `schema` (regardless of `required`).
fn find_discriminator_prop_tag(
  schema : @spec.Schema,
  disc_prop : String,
) -> (Bool, String?) {
  for entry in schema.properties {
    if entry.0 != disc_prop {
      continue
    }
    match entry.1 {
      @spec.Item(prop_schema) => {
        match prop_schema.const_ {
          Some(@spec.Str(tag_value)) => return (true, Some(tag_value))
          _ => ()
        }
        match prop_schema.enum_ {
          Some(values) if values.length() == 1 =>
            match (values[0], prop_schema.type_) {
              (@spec.Str(tag_value), Some("string") | None) =>
                return (true, Some(tag_value))
              _ => ()
            }
          _ => ()
        }
        return (true, None)
      }
      @spec.Ref(_) => return (true, None)
    }
  }
  (false, None)
}

///|
/// Extract a `MemberTag` for a known discriminator `disc_prop`, falling back
/// to `fallback_tag` (from `discriminator.mapping` or component name per OAS
/// §4.7.25) when the wrapper schema declares `disc_prop` without repeating a
/// single-valued enum/const, or inherits it via `allOf`.
fn member_tag_for_discriminator(
  schema : @spec.Schema,
  disc_prop : String,
  fallback_tag : String,
) -> MemberTag? {
  // First check standard `member_tag_model` if it matches `disc_prop`.
  match member_tag_model(schema) {
    Some(tag) if tag.tag_property == disc_prop => return Some(tag)
    _ => ()
  }
  let payload_refs : Array[String] = []
  let inline_items : Array[@spec.Schema] = []
  let mut found_prop = false
  let mut found_val : String? = None
  let (direct_found, direct_val) = find_discriminator_prop_tag(
    schema, disc_prop,
  )
  if direct_found {
    found_prop = true
    found_val = direct_val
  }
  match schema.all_of {
    Some(all_of_members) =>
      for branch in all_of_members {
        match branch {
          @spec.Item(sub) => {
            inline_items.push(sub)
            let (sub_found, sub_val) = find_discriminator_prop_tag(
              sub, disc_prop,
            )
            if sub_found {
              found_prop = true
              if sub_val is Some(_) {
                found_val = sub_val
              }
            }
          }
          @spec.Ref(target) =>
            match ref_component(target.ref_) {
              Some(comp) => payload_refs.push(comp)
              None => ()
            }
        }
      }
    None => ()
  }
  let tag_value = match found_val {
    Some(v) => v
    None =>
      if found_prop || !payload_refs.is_empty() {
        fallback_tag
      } else {
        return None
      }
  }
  let mut has_inline = has_non_tag_properties(schema, disc_prop)
  for item in inline_items {
    if has_non_tag_properties(item, disc_prop) {
      has_inline = true
    }
  }
  Some({
    tag_property: disc_prop,
    tag_value,
    payload_refs,
    has_inline_payload_fields: has_inline,
  })
}

///|
/// Pass 2: detect Encoding A discriminator unions using the decoded `@spec.Schema`
/// (zero raw-node parsing). Validates every wrapper exists and matches the
/// discriminator's `propertyName`.
fn IrBuilder::detect_discriminator_wrappers(
  self : IrBuilder,
  component : String,
  schema : @spec.Schema,
) -> Array[String]? {
  let disc = match schema.discriminator {
    Some(d) => d
    None => return None
  }
  let one_of = match schema.one_of {
    Some(members) => members
    None =>
      match schema.any_of {
        Some(members) => members
        None => return None
      }
  }
  let wrappers : Array[String] = []
  let wrapper_mapped_tag : Map[String, String] = Map([])
  let seen : Map[String, Unit] = Map([])
  let resolve_disc_ref = (ref_str : String) => {
    match ref_component(ref_str) {
      Some(c) => Some(c)
      None =>
        // OAS 3.0/3.1 §4.7.25 allows shorthand schema names in `discriminator.mapping`
        if !ref_str.contains("#") &&
          !ref_str.contains("/") &&
          self.component_schemas.contains(ref_str) {
          Some(ref_str)
        } else {
          None
        }
    }
  }
  for entry in disc.mapping {
    let (wire_key, ref_str) = entry
    match resolve_disc_ref(ref_str) {
      Some(wrapper) => {
        if !wrapper_mapped_tag.contains(wrapper) {
          wrapper_mapped_tag[wrapper] = wire_key
        }
        if !seen.contains(wrapper) {
          seen[wrapper] = ()
          wrappers.push(wrapper)
        }
      }
      None => ()
    }
  }
  // Always merge `oneOf`/`anyOf` branches so partial `discriminator.mapping`
  // tables never drop unmapped branches.
  for branch in one_of {
    match branch {
      @spec.Ref(target) =>
        match ref_component(target.ref_) {
          Some(wrapper) =>
            if !seen.contains(wrapper) {
              seen[wrapper] = ()
              wrappers.push(wrapper)
            }
          None => return None
        }
      @spec.Item(_) => return None
    }
  }
  if wrappers.is_empty() {
    return None
  }
  let union_ptr = "/components/schemas/\{component}"
  for wrapper in wrappers {
    let wrapper_schema = match self.lookup_component_schema(wrapper) {
      Some(s) => s
      None => {
        self.diags.error(
          "E-dangling-ref",
          union_ptr,
          "discriminator wrapper \"\{wrapper}\" does not exist",
        )
        return None
      }
    }
    let fallback_tag = wrapper_mapped_tag.get(wrapper).unwrap_or(wrapper)
    match
      member_tag_for_discriminator(
        wrapper_schema,
        disc.property_name,
        fallback_tag,
      ) {
      Some(_) => ()
      None => {
        self.diags.unsupported(
          "W-union-discriminator",
          "/components/schemas/\{wrapper}",
          "discriminator wrapper has no recognizable tag; falling back",
        )
        return None
      }
    }
  }
  Some(wrappers)
}

///|
/// Build a payload for a wrapper/member given its decoded schema and tag.
/// Handles:
/// - single `$ref` payload (collapsing empty-object payloads like `Empty` to `Unit`)
/// - multi-`$ref` `allOf` mixins (flattened into inline `Fields`)
/// - inline object properties (both plain-object wrappers and `allOf` wrappers)
/// - unit variants (tag alone)
/// Returns `None` on unrecoverable errors (diagnostic already emitted).
fn IrBuilder::lower_tagged_payload(
  self : IrBuilder,
  member_schema : @spec.Schema,
  tag : MemberTag,
  pointer : String,
  name_context : String,
) -> VariantPayload? raise @spec.SpecError {
  if tag.payload_refs.length() == 1 && !tag.has_inline_payload_fields {
    let payload_component = tag.payload_refs[0]
    if !self.component_schemas.contains(payload_component) {
      self.diags.error(
        "E-dangling-ref",
        pointer,
        "$ref points to missing component schema \"\{payload_component}\"",
      )
      return None
    }
    let payload_name = self.ensure_component(payload_component)
    if self.is_empty_object_component(payload_component) {
      return Some(Unit)
    }
    return Some(NewType(Named(payload_name)))
  }
  // Collect inline fields (either plain object or allOf inline members,
  // plus flattened fields from a single $ref if mixed with inline props).
  let field_namer = @name.Namer::new()
  let fields : Array[FieldIR] = []
  let seen_wires : Map[String, Unit] = Map([])
  fn append_schema_fields(src : @spec.Schema) -> Bool raise @spec.SpecError {
    for entry in src.properties {
      let (prop_name, prop_ref) = entry
      if prop_name == tag.tag_property || seen_wires.contains(prop_name) {
        continue
      }
      seen_wires[prop_name] = ()
      let prop_ptr = @spec.pointer_join(
        @spec.pointer_join(pointer, "properties"),
        prop_name,
      )
      let field = match
        self.field_from_property(
          prop_name,
          prop_ref,
          src.required.contains(prop_name),
          field_namer,
          pointer=prop_ptr,
          name_context=name_context + "." + prop_name,
        ) {
        Some(f) => f
        None => return false
      }
      fields.push(field)
    }
    true
  }

  if !append_schema_fields(member_schema) {
    return None
  }
  match member_schema.all_of {
    Some(all_of_members) =>
      for m in all_of_members {
        match m {
          @spec.Item(sub) => if !append_schema_fields(sub) { return None }
          @spec.Ref(target) =>
            match self.resolve_schema_ref_component(target.ref_, pointer) {
              Some(comp) => {
                let comp_name = self.ensure_component(comp)
                if !self.is_empty_object_component(comp) {
                  match self.unwrapped_record(comp_name) {
                    Some(parent_fields) =>
                      for pf in parent_fields {
                        if pf.wire != tag.tag_property &&
                          !seen_wires.contains(pf.wire) {
                          seen_wires[pf.wire] = ()
                          fields.push({
                            ..pf,
                            name: field_namer.unique(pf.name),
                          })
                        }
                      }
                    None => ()
                  }
                }
              }
              None => return None
            }
        }
      }
    None => ()
  }
  if fields.is_empty() {
    Some(Unit)
  } else {
    Some(Fields(fields))
  }
}

///|
/// Encoding A: discriminator + mapping over wrapper components.
fn IrBuilder::build_discriminated_union(
  self : IrBuilder,
  component : String,
  schema : @spec.Schema,
  mb_name : String,
  docs : Array[String],
) -> TypeDef? raise @spec.SpecError {
  let union_ptr = "/components/schemas/\{component}"
  if !schema.properties.is_empty() || schema.all_of is Some(_) {
    self.diags.warning(
      "W-combinator-mixed", union_ptr, "discriminated union schema also defines outer properties/allOf; outer properties/allOf are not merged into the union",
    )
  }
  let disc = match schema.discriminator {
    Some(d) => d
    None => return None
  }
  let tag_property = disc.property_name
  let mapping_pairs : Array[(String, String)] = []
  let seen_wrappers : Map[String, Unit] = Map([])
  for pair in disc.mapping {
    let (wire_tag, raw_ref) = pair
    let resolved_ref = if !raw_ref.contains("#") && !raw_ref.contains("/") {
      if self.component_schemas.contains(raw_ref) {
        "#/components/schemas/\{@spec.json_pointer_escape(raw_ref)}"
      } else {
        self.diags.error(
          "E-dangling-ref",
          union_ptr,
          "discriminator mapping shorthand target \"\{raw_ref}\" does not exist in components.schemas",
        )
        return None
      }
    } else {
      raw_ref
    }
    match ref_component(resolved_ref) {
      Some(w) => seen_wrappers[w] = ()
      None => ()
    }
    mapping_pairs.push((wire_tag, resolved_ref))
  }
  let members_opt = match schema.one_of {
    Some(m) => Some(m)
    None => schema.any_of
  }
  match members_opt {
    Some(members) =>
      for branch in members {
        match branch {
          @spec.Ref(target) =>
            match ref_component(target.ref_) {
              Some(wrapper) if !seen_wrappers.contains(wrapper) => {
                seen_wrappers[wrapper] = ()
                let tag_value = match self.lookup_component_schema(wrapper) {
                  Some(ws) =>
                    match
                      member_tag_for_discriminator(ws, tag_property, wrapper) {
                      Some(t) => t.tag_value
                      None => wrapper
                    }
                  None => wrapper
                }
                mapping_pairs.push((tag_value, target.ref_))
              }
              _ => ()
            }
          @spec.Item(_) => ()
        }
      }
    None => ()
  }
  let variant_namer = @name.Namer::new()
  let seen_wire_tags : Map[String, Unit] = Map([])
  let variants : Array[VariantIR] = []
  for pair in mapping_pairs {
    let (wire_tag, ref_str) = pair
    if seen_wire_tags.contains(wire_tag) {
      self.diags.error(
        "E-union",
        union_ptr,
        "duplicate discriminator wire tag \"\{wire_tag}\"",
      )
      return None
    }
    seen_wire_tags[wire_tag] = ()
    let wrapper_component = match
      self.resolve_schema_ref_component(ref_str, union_ptr) {
      Some(c) => c
      None => return None
    }
    let wrapper_schema = match self.lookup_component_schema(wrapper_component) {
      Some(s) => s
      None => return None
    }
    let tag = match
      member_tag_for_discriminator(wrapper_schema, tag_property, wire_tag) {
      Some(t) => t
      None => {
        self.diags.error(
          "E-union",
          "/components/schemas/\{wrapper_component}",
          "discriminator wrapper has no recognizable tag",
        )
        return None
      }
    }
    let variant_name = variant_namer.unique_type(@name.ident_pascal(wire_tag))
    let payload = match
      self.lower_tagged_payload(
        wrapper_schema,
        tag,
        "/components/schemas/\{wrapper_component}",
        mb_name + "." + variant_name,
      ) {
      Some(p) => p
      None => return None
    }
    variants.push({
      name: variant_name,
      wire_tag,
      payload,
      docs: docs_from_option(wrapper_schema.description),
    })
  }
  let is_open = ext_bool(
    schema.extras,
    "x-moonbit-open",
    "/components/schemas/\{component}",
    self.diags,
  ).unwrap_or(self.options.open_tagged_unions)
  let unknown_variant = if is_open {
    Some(allocate_unknown_variant(variant_namer))
  } else {
    None
  }
  let tagged_name = if schema.nullable {
    self.type_namer.unique_type(mb_name + "Value")
  } else {
    mb_name
  }
  let tagged_def = TaggedEnum({
    name: tagged_name,
    tag_property,
    variants,
    open: is_open,
    unknown_variant,
    docs,
    example: schema.example,
    deprecated: schema.deprecated,
    source: component,
  })
  if schema.nullable {
    self.add_def(tagged_def)
    Some(
      Alias({
        name: mb_name,
        target: make_optional(Named(tagged_name)),
        docs,
        example: schema.example,
        deprecated: schema.deprecated,
        source: component,
      }),
    )
  } else {
    Some(tagged_def)
  }
}

///|
/// Try lowering a `oneOf` schema as Encoding B (inline/ref members each carrying
/// a consistent single-valued required string enum property).
/// Returns `Some(TaggedEnumDef)` if ALL members carry consistent distinct tags;
/// returns `None` without error if members are untagged (caller can try
/// untagged structural union or emit diagnostic).
/// Sets `hard_error` (diagnostic emitted) if members had tags that disagreed or
/// collided.
fn IrBuilder::try_build_member_tagged_union(
  self : IrBuilder,
  source : String,
  schema : @spec.Schema,
  members : Array[@spec.RefOr[@spec.Schema]],
  keyword : String,
  mb_name : String,
  has_null : Bool,
  docs : Array[String],
  pointer : String,
) -> (TypeDef?, Bool) raise @spec.SpecError {
  if members.is_empty() {
    return (None, false)
  }
  // Pre-check pass 1: resolve every member and confirm ALL members carry a
  // `MemberTag` before enforcing tag-property consistency, so mixed
  // externally-tagged unions like `[{A: const "x"}, {B: const "y"}, {const: "None"}]`
  // never fail order-dependently with `E-union`.
  let candidates : Array[(@spec.Schema, MemberTag, String)] = []
  for i, branch in members {
    let member_ptr = pointer + "/" + keyword + "/" + i.to_string()
    let member_schema = match branch {
      @spec.Item(item) => item
      @spec.Ref(target) =>
        match ref_component(target.ref_) {
          Some(comp) =>
            if self.component_schemas.contains(comp) {
              match self.lookup_component_schema(comp) {
                Some(s) => s
                None => return (None, true)
              }
            } else {
              self.diags.error(
                "E-dangling-ref",
                member_ptr,
                "$ref points to missing component schema \"\{comp}\"",
              )
              return (None, true)
            }
          None =>
            if target.ref_.has_prefix("#/") {
              match self.resolver.resolve_ref_chain(target.ref_) {
                Some(node) =>
                  match @spec.decode_schema(node, member_ptr, self.diags) {
                    Some(@spec.Item(s)) => s
                    _ => return (None, false)
                  }
                None => return (None, false)
              }
            } else {
              ignore(self.resolve_schema_ref_component(target.ref_, member_ptr))
              return (None, true)
            }
        }
    }
    let tag = match member_tag_model(member_schema) {
      Some(t) => t
      None => return (None, false)
    }
    candidates.push((member_schema, tag, member_ptr))
  }
  // Pre-check pass 2: verify consistent tag property and unique wire tags.
  let resolved : Array[(@spec.Schema, MemberTag, String)] = []
  let mut tag_property = ""
  let seen_tags : Map[String, Unit] = Map([])
  for entry in candidates {
    let (member_schema, tag, member_ptr) = entry
    if tag_property == "" {
      tag_property = tag.tag_property
    } else if tag.tag_property != tag_property {
      self.diags.error(
        "E-union",
        member_ptr,
        "\{keyword} member tags on \"\{tag.tag_property}\", expected \"\{tag_property}\"",
      )
      return (None, true)
    }
    if seen_tags.contains(tag.tag_value) {
      self.diags.error(
        "E-union",
        member_ptr,
        "duplicate \{keyword} wire tag \"\{tag.tag_value}\"",
      )
      return (None, true)
    }
    seen_tags[tag.tag_value] = ()
    resolved.push((member_schema, tag, member_ptr))
  }
  let target_name = if has_null {
    self.type_namer.unique_type(mb_name + "Value")
  } else {
    mb_name
  }
  let variant_namer = @name.Namer::new()
  let variants : Array[VariantIR] = []
  for entry in resolved {
    let (member_schema, tag, member_ptr) = entry
    let variant_name = variant_namer.unique_type(
      @name.ident_pascal(tag.tag_value),
    )
    let payload = match
      self.lower_tagged_payload(
        member_schema,
        tag,
        member_ptr,
        target_name + "." + variant_name,
      ) {
      Some(p) => p
      None => return (None, true)
    }
    variants.push({
      name: variant_name,
      wire_tag: tag.tag_value,
      payload,
      docs: docs_from_option(member_schema.description),
    })
  }
  let is_open = ext_bool(schema.extras, "x-moonbit-open", pointer, self.diags).unwrap_or(
    self.options.open_tagged_unions,
  )
  let unknown_variant = if is_open {
    Some(allocate_unknown_variant(variant_namer))
  } else {
    None
  }
  let tagged_def = TaggedEnum({
    name: target_name,
    tag_property,
    variants,
    open: is_open,
    unknown_variant,
    docs,
    example: if has_null {
      None
    } else {
      schema.example
    },
    deprecated: schema.deprecated,
    source,
  })
  if has_null {
    self.add_def(tagged_def)
    (
      Some(
        Alias({
          name: mb_name,
          target: FieldType::Optional(Named(target_name)),
          docs,
          example: schema.example,
          deprecated: schema.deprecated,
          source,
        }),
      ),
      false,
    )
  } else {
    (Some(tagged_def), false)
  }
}

///|
priv enum ExternalBranchItem {
  ExtUnit(String, Array[String])
  ExtObject(String, @spec.RefOr[@spec.Schema], String, Array[String])
}

///|
/// Classify one branch of an externally-tagged `oneOf`/`anyOf` enum (Rust
/// `serde` default wire format):
/// - string literal (`{ "const": "<Tag>" }`, `{ "type": "string", "enum": ["<Tag>"] }`,
///   or inline grouped unit string enum `{ "type": "string", "enum": ["<Tag1>", ...] }`)
/// - single-required-property object
///   (`{ "type": "object", "required": ["<Tag>"], "properties": { "<Tag>": <Payload> } }`)
fn classify_external_branch(
  schema : @spec.Schema,
  is_ref~ : Bool,
  base_ptr~ : String,
) -> Array[ExternalBranchItem]? {
  if schema.nullable || schema.types.length() > 1 {
    return None
  }
  if schema.all_of is Some(_) ||
    schema.one_of is Some(_) ||
    schema.any_of is Some(_) ||
    schema.not is Some(_) ||
    schema.items is Some(_) {
    return None
  }
  // Case 1: unit string literal(s)
  if schema.properties.is_empty() &&
    schema.additional_properties is None &&
    (schema.type_ is None || schema.type_ is Some("string")) {
    let vdocs = docs_from_option(schema.description)
    match (schema.const_, schema.enum_) {
      (Some(@spec.Str(tag)), None) => return Some([ExtUnit(tag, vdocs)])
      (Some(@spec.Str(tag)), Some(values)) =>
        if values.length() == 1 && values[0] == @spec.Str(tag) {
          return Some([ExtUnit(tag, vdocs)])
        } else {
          return None
        }
      (None, Some(values)) if !values.is_empty() &&
        (!is_ref || values.length() == 1) => {
        let out : Array[ExternalBranchItem] = []
        let per_docs = if values.length() == 1 { vdocs } else { [] }
        for v in values {
          match v {
            @spec.Str(tag) => out.push(ExtUnit(tag, per_docs))
            _ => return None
          }
        }
        return Some(out)
      }
      _ => return None
    }
  }
  // Case 2: single-required-property object wrapper
  let is_obj_type = schema.type_ is Some("object") ||
    (schema.type_ is None && !schema.properties.is_empty())
  let allows_no_extra = schema.additional_properties is None ||
    schema.additional_properties
    is Some(@spec.AdditionalProperties::Allowed(false))
  if is_obj_type &&
    allows_no_extra &&
    schema.const_ is None &&
    schema.enum_ is None &&
    schema.properties.length() == 1 {
    let (prop_name, prop_ref) = schema.properties[0]
    if schema.required.length() == 1 && schema.required[0] == prop_name {
      let prop_ptr = @spec.pointer_join(
        @spec.pointer_join(base_ptr, "properties"),
        prop_name,
      )
      let vdocs = match schema.description {
        Some(_) => docs_from_option(schema.description)
        None =>
          match prop_ref {
            @spec.Item(ps) => docs_from_option(ps.description)
            @spec.Ref(r) => docs_from_option(r.description)
          }
      }
      return Some([ExtObject(prop_name, prop_ref, prop_ptr, vdocs)])
    }
  }
  None
}

///|
/// Try lowering a `oneOf`/`anyOf` schema as an externally-tagged enum where
/// every branch is either a string literal (`"Keep"`) or a single-required-key
/// object (`{"Set": <Payload>}`) with mutually disjoint tag keys across all
/// branches. If all branches are string literals (zero object branches),
/// lowers cleanly to a `StringEnum`.
fn IrBuilder::try_build_externally_tagged_union(
  self : IrBuilder,
  source : String,
  schema : @spec.Schema,
  members : Array[@spec.RefOr[@spec.Schema]],
  keyword : String,
  mb_name : String,
  has_null : Bool,
  docs : Array[String],
  pointer : String,
) -> (TypeDef?, Bool) raise @spec.SpecError {
  if members.length() < 2 {
    return (None, false)
  }
  let parsed : Array[ExternalBranchItem] = []
  let seen_tags : Map[String, Unit] = Map([])
  let mut object_count : Int32 = 0
  for i, branch in members {
    let member_ptr = pointer + "/" + keyword + "/" + i.to_string()
    let (member_schema, is_ref, base_ptr) = match branch {
      @spec.Item(item) => (item, false, member_ptr)
      @spec.Ref(target) => {
        let sib_nullable = target.siblings
          .iter()
          .any(fn(pair) { pair.0 == "nullable" && pair.1 is @spec.Bool(true) })
        if sib_nullable {
          return (None, false)
        }
        match ref_component(target.ref_) {
          Some(comp) =>
            match self.lookup_component_schema(comp) {
              Some(s) => (s, true, "/components/schemas/\{comp}")
              None => return (None, false)
            }
          None =>
            if target.ref_.has_prefix("#/") {
              match self.resolver.resolve_ref_chain(target.ref_) {
                Some(node) => {
                  let probe_diags = @spec.Diagnostics::new(mode=@spec.Lenient)
                  match @spec.decode_schema(node, member_ptr, probe_diags) {
                    Some(@spec.Item(s)) => (s, true, target.ref_[1:].to_owned())
                    _ => return (None, false)
                  }
                }
                None => return (None, false)
              }
            } else {
              return (None, false)
            }
        }
      }
    }
    let items = match
      classify_external_branch(member_schema, is_ref~, base_ptr~) {
      Some(xs) => xs
      None => return (None, false)
    }
    for item in items {
      let tag_key = match item {
        ExtUnit(k, _) => k
        ExtObject(k, _, _, _) => {
          object_count += 1
          k
        }
      }
      if seen_tags.contains(tag_key) {
        return (None, false)
      }
      seen_tags[tag_key] = ()
      parsed.push(item)
    }
  }
  if parsed.is_empty() {
    return (None, false)
  }
  let target_name = if has_null {
    self.type_namer.unique_type(mb_name + "Value")
  } else {
    mb_name
  }
  // All string literals (0 object branches) -> clean StringEnum with `to_wire()`
  if object_count == 0 {
    let nodes : Array[@spec.Node] = []
    for item in parsed {
      match item {
        ExtUnit(tag, _) => nodes.push(@spec.Str(tag))
        ExtObject(_, _, _, _) => ()
      }
    }
    let enum_def = self.string_enum_def(
      source, target_name, nodes, schema, pointer,
    )
    if has_null {
      self.add_def(enum_def)
      return (
        Some(
          Alias({
            name: mb_name,
            target: FieldType::Optional(Named(target_name)),
            docs,
            example: schema.example,
            deprecated: schema.deprecated,
            source,
          }),
        ),
        false,
      )
    }
    return (Some(enum_def), false)
  }
  let variant_namer = @name.Namer::new()
  let variants : Array[ExternalVariantIR] = []
  for item in parsed {
    match item {
      ExtUnit(wire_tag, vdocs) => {
        let variant_name = variant_namer.unique_type(
          @name.ident_pascal(wire_tag),
        )
        variants.push({
          name: variant_name,
          wire_tag,
          payload: None,
          docs: vdocs,
        })
      }
      ExtObject(wire_tag, prop_ref, prop_ptr, vdocs) => {
        let variant_name = variant_namer.unique_type(
          @name.ident_pascal(wire_tag),
        )
        let payload_ft = match
          self.field_type_of_ref(
            prop_ref,
            pointer=prop_ptr,
            name_context=target_name + "." + variant_name,
          ) {
          Some(ft) => ft
          None => return (None, true)
        }
        variants.push({
          name: variant_name,
          wire_tag,
          payload: Some(payload_ft),
          docs: vdocs,
        })
      }
    }
  }
  let is_open = ext_bool(schema.extras, "x-moonbit-open", pointer, self.diags).unwrap_or(
    self.options.open_tagged_unions,
  )
  let unknown_variant = if is_open {
    Some(allocate_unknown_variant(variant_namer))
  } else {
    None
  }
  let ext_def = ExternallyTaggedEnum({
    name: target_name,
    variants,
    open: is_open,
    unknown_variant,
    docs,
    example: if has_null {
      None
    } else {
      schema.example
    },
    deprecated: schema.deprecated,
    source,
  })
  if has_null {
    self.add_def(ext_def)
    (
      Some(
        Alias({
          name: mb_name,
          target: FieldType::Optional(Named(target_name)),
          docs,
          example: schema.example,
          deprecated: schema.deprecated,
          source,
        }),
      ),
      false,
    )
  } else {
    (Some(ext_def), false)
  }
}

///|
/// Classify a `oneOf` member's JSON shape bucket for untagged structural unions
/// Two members in the same bucket are structurally indistinguishable.
fn json_shape_bucket(
  branch : @spec.RefOr[@spec.Schema],
  builder : IrBuilder,
) -> String? {
  let schema = match branch {
    @spec.Item(s) => Some(s)
    @spec.Ref(target) =>
      match ref_component(target.ref_) {
        Some(comp) => builder.lookup_component_schema(comp)
        None => None
      }
  }
  match schema {
    Some(s) =>
      match s.type_ {
        Some("object") => Some("object")
        Some("array") => Some("array")
        Some("string") | Some("char") => Some("string")
        Some("integer") | Some("number") => Some("number")
        Some("boolean") => Some("boolean")
        _ =>
          if !s.properties.is_empty() || s.additional_properties is Some(_) {
            Some("object")
          } else if s.items is Some(_) {
            Some("array")
          } else {
            None
          }
      }
    None => None
  }
}

///|
/// Lower a `oneOf` or `anyOf` schema (component or promoted inline):
/// 1. Single member `[X]` -> `Alias(X)`
/// 2. `[X, null]` -> `Alias(Optional(X))`
/// 3. Encoding B tagged union -> `TaggedEnum`
/// 4. Shape-distinguishable untagged union (e.g. `number | object`) -> `UntaggedEnum`
/// 5. Indistinguishable untagged union -> diagnostic + `Alias(JsonValue)`
fn IrBuilder::build_union_def(
  self : IrBuilder,
  source : String,
  schema : @spec.Schema,
  members : Array[@spec.RefOr[@spec.Schema]],
  keyword : String,
  mb_name : String,
  docs : Array[String],
  pointer : String,
) -> TypeDef? raise @spec.SpecError {
  if !schema.properties.is_empty() || schema.all_of is Some(_) {
    self.diags.warning(
      "W-combinator-mixed",
      pointer,
      "schema combines \{keyword} with properties/allOf; outer properties/allOf are not merged into the union",
    )
  }
  // 1. [X, null] -> Optional alias (guard cyclic aliases via `alias_in_progress`)
  match unwrap_nullable_one_of(members) {
    Some(other) => {
      match other {
        @spec.Ref(target) =>
          match ref_component(target.ref_) {
            Some(c) => {
              let tmb = self.moonbit_component_name(c)
              if tmb == mb_name || self.alias_in_progress.contains(tmb) {
                self.diags.error(
                  "E-ref-cycle",
                  pointer,
                  "cyclic \{keyword} alias \"\{mb_name}\" -> \"\{tmb}\"; falling back to JSON",
                )
                return Some(
                  Alias({
                    name: mb_name,
                    target: JsonValue,
                    docs,
                    example: schema.example,
                    deprecated: schema.deprecated,
                    source,
                  }),
                )
              }
            }
            None => ()
          }
        @spec.Item(_) => ()
      }
      self.alias_in_progress.push(mb_name)
      let inner_opt = self.field_type_of_ref(
        other,
        pointer~,
        name_context=mb_name,
      )
      self.pop_alias_guard(mb_name)
      match inner_opt {
        Some(inner) =>
          return Some(
            Alias({
              name: mb_name,
              target: make_optional(inner),
              docs,
              example: schema.example,
              deprecated: schema.deprecated,
              source,
            }),
          )
        None => return None
      }
    }
    None => ()
  }
  // Strip any null member from 3+ member unions (e.g. `[A, B, null]`) and
  // remember nullability.
  let non_null : Array[@spec.RefOr[@spec.Schema]] = []
  let mut has_null = schema.nullable
  for m in members {
    if is_null_one_of_member(m) {
      has_null = true
    } else {
      non_null.push(m)
    }
  }
  let effective_members = if !non_null.is_empty() { non_null } else { members }
  // 2. Encoding B tagged union (must run before 1-member unwrap so single-variant
  //    tagged unions like `FieldSource` keep their clean enum representation!)
  let (tagged_opt, hard_error) = self.try_build_member_tagged_union(
    source, schema, effective_members, keyword, mb_name, has_null, docs, pointer,
  )
  match tagged_opt {
    Some(def) => return Some(def)
    None => if hard_error { return None }
  }
  // 2b. Single non-tagged member `[X]` -> unwrap alias (guard cyclic aliases)
  if effective_members.length() == 1 {
    let only = effective_members[0]
    match only {
      @spec.Ref(target) =>
        match ref_component(target.ref_) {
          Some(c) => {
            let tmb = self.moonbit_component_name(c)
            if tmb == mb_name || self.alias_in_progress.contains(tmb) {
              self.diags.error(
                "E-ref-cycle",
                pointer,
                "cyclic \{keyword} alias \"\{mb_name}\" -> \"\{tmb}\"; falling back to JSON",
              )
              return Some(
                Alias({
                  name: mb_name,
                  target: JsonValue,
                  docs,
                  example: schema.example,
                  deprecated: schema.deprecated,
                  source,
                }),
              )
            }
          }
          None => ()
        }
      @spec.Item(_) => ()
    }
    self.alias_in_progress.push(mb_name)
    let inner_opt = self.field_type_of_ref(only, pointer~, name_context=mb_name)
    self.pop_alias_guard(mb_name)
    match inner_opt {
      Some(inner) =>
        return Some(
          Alias({
            name: mb_name,
            target: if has_null {
              make_optional(inner)
            } else {
              inner
            },
            docs,
            example: schema.example,
            deprecated: schema.deprecated,
            source,
          }),
        )
      None => return None
    }
  }
  // 2c. Externally-tagged enum (Rust serde / Golem 1.6 single-key object and/or
  //     string-literal `const`/`enum` branches with mutually disjoint tags)
  let (ext_opt, ext_hard_error) = self.try_build_externally_tagged_union(
    source, schema, effective_members, keyword, mb_name, has_null, docs, pointer,
  )
  match ext_opt {
    Some(def) => return Some(def)
    None => if ext_hard_error { return None }
  }
  // 3. Shape-distinguishable untagged structural union (distinct JSON shapes)
  let buckets : Map[String, Unit] = Map([])
  let mut all_distinct_shapes = effective_members.length() >= 2
  let member_buckets : Array[String] = []
  for branch in effective_members {
    match json_shape_bucket(branch, self) {
      Some(bucket) =>
        if buckets.contains(bucket) {
          all_distinct_shapes = false
          break
        } else {
          buckets[bucket] = ()
          member_buckets.push(bucket)
        }
      None => {
        all_distinct_shapes = false
        break
      }
    }
  }
  if all_distinct_shapes {
    let variant_namer = @name.Namer::new()
    let variants : Array[UntaggedVariantIR] = []
    for i, branch in effective_members {
      let bucket = member_buckets[i]
      let variant_name = variant_namer.unique_type(@name.ident_pascal(bucket))
      let member_ptr = pointer + "/" + keyword + "/" + i.to_string()
      let member_type = match
        self.field_type_of_ref(
          branch,
          pointer=member_ptr,
          name_context=mb_name + "." + variant_name,
        ) {
        Some(ft) => ft
        None => return None
      }
      variants.push({ name: variant_name, type_: member_type, })
    }
    if has_null {
      let inner_name = self.type_namer.unique_type(mb_name + "Value")
      self.add_def(
        UntaggedEnum({
          name: inner_name,
          variants,
          docs,
          example: None,
          deprecated: schema.deprecated,
          source,
        }),
      )
      return Some(
        Alias({
          name: mb_name,
          target: FieldType::Optional(Named(inner_name)),
          docs,
          example: schema.example,
          deprecated: schema.deprecated,
          source,
        }),
      )
    }
    return Some(
      UntaggedEnum({
        name: mb_name,
        variants,
        docs,
        example: schema.example,
        deprecated: schema.deprecated,
        source,
      }),
    )
  }
  // 4. Indistinguishable untagged union -> diagnostic + JSON fallback
  let diag_code = if keyword == "anyOf" {
    "W-anyof-overlap"
  } else {
    "W-untagged-union"
  }
  self.diags.unsupported(
    diag_code,
    pointer,
    "untagged \{keyword} union of \{members.length()} members cannot be decoded structurally; kept as JSON",
  )
  Some(
    Alias({
      name: mb_name,
      target: if has_null {
        FieldType::Optional(JsonValue)
      } else {
        JsonValue
      },
      docs,
      example: schema.example,
      deprecated: schema.deprecated,
      source,
    }),
  )
}

///|
fn IrBuilder::build_one_of_def(
  self : IrBuilder,
  source : String,
  schema : @spec.Schema,
  mb_name : String,
  docs : Array[String],
  pointer : String,
) -> TypeDef? raise @spec.SpecError {
  match schema.one_of {
    Some(members) =>
      self.build_union_def(
        source, schema, members, "oneOf", mb_name, docs, pointer,
      )
    None => None
  }
}

///|
fn IrBuilder::build_any_of_def(
  self : IrBuilder,
  source : String,
  schema : @spec.Schema,
  mb_name : String,
  docs : Array[String],
  pointer : String,
) -> TypeDef? raise @spec.SpecError {
  match schema.any_of {
    Some(members) =>
      self.build_union_def(
        source, schema, members, "anyOf", mb_name, docs, pointer,
      )
    None => None
  }
}

///|
/// Lower an OpenAPI 3.1 multi-type array (2+ non-null types, e.g.
/// `type: ["string", "integer"]` or `["string", "boolean", "null"]`) into a
/// shape-distinguishable `UntaggedEnum`, or `JsonValue` with diagnostic if two
/// types share a JSON bucket (e.g. `["integer", "number"]`).
fn IrBuilder::build_multi_type_def(
  self : IrBuilder,
  source : String,
  schema : @spec.Schema,
  non_null_types : Array[String],
  mb_name : String,
  docs : Array[String],
  pointer : String,
) -> TypeDef? raise @spec.SpecError {
  let buckets : Map[String, Unit] = Map([])
  let variant_namer = @name.Namer::new()
  let variants : Array[UntaggedVariantIR] = []
  let mut overlapping = false
  let raw_fmt = schema.format.unwrap_or("")
  let is_int_fmt = raw_fmt == "int32" ||
    raw_fmt == "int64" ||
    raw_fmt == "uint32" ||
    raw_fmt == "uint64" ||
    raw_fmt == "int16" ||
    raw_fmt == "uint16" ||
    raw_fmt == "int8" ||
    raw_fmt == "uint8"
  let is_num_fmt = raw_fmt == "float" || raw_fmt == "double"
  for t in non_null_types {
    let (bucket, ft) : (String, FieldType) = match t {
      "string" =>
        (
          "string",
          Prim(Str(if is_int_fmt || is_num_fmt { "" } else { raw_fmt })),
        )
      "integer" => {
        let int_fmt = if is_int_fmt {
          raw_fmt
        } else {
          infer_int_format_from_bounds(schema.constraints)
        }
        ("number", Prim(Int(int_fmt)))
      }
      "number" => ("number", Prim(Num(if is_num_fmt { raw_fmt } else { "" })))
      "boolean" => ("boolean", Prim(Bool))
      "array" => {
        let elem = match schema.items {
          Some(items_ref) =>
            self
            .field_type_of_ref(
              items_ref,
              pointer=@spec.pointer_join(pointer, "items"),
              name_context=mb_name + ".Item",
            )
            .unwrap_or(JsonValue)
          None => JsonValue
        }
        ("array", List(elem))
      }
      "object" =>
        if !schema.properties.is_empty() {
          let rec = self.promote_inline_object(
            schema,
            pointer~,
            name_context=mb_name + ".Object",
          )
          ("object", Named(rec))
        } else {
          match schema.additional_properties {
            Some(@spec.AdditionalProperties::Schema(vs)) => {
              let vt = self
                .field_type_of_ref(
                  vs,
                  pointer=@spec.pointer_join(pointer, "additionalProperties"),
                  name_context=mb_name + ".Value",
                )
                .unwrap_or(JsonValue)
              ("object", MapTo(vt))
            }
            _ => ("object", MapTo(JsonValue))
          }
        }
      _ => {
        overlapping = true
        break
      }
    }
    if buckets.contains(bucket) {
      overlapping = true
      break
    }
    buckets[bucket] = ()
    let vname = variant_namer.unique_type(@name.ident_pascal(t))
    variants.push({ name: vname, type_: ft, })
  }
  if overlapping || variants.length() < 2 {
    let joined = non_null_types.join(", ")
    self.diags.unsupported(
      "W-multi-type",
      pointer,
      "type array [\{joined}] has overlapping JSON shapes; kept as JSON",
    )
    return Some(
      Alias({
        name: mb_name,
        target: if schema.nullable {
          FieldType::Optional(JsonValue)
        } else {
          JsonValue
        },
        docs,
        example: schema.example,
        deprecated: schema.deprecated,
        source,
      }),
    )
  }
  if schema.nullable {
    let inner_name = self.type_namer.unique_type(mb_name + "Value")
    self.add_def(
      UntaggedEnum({
        name: inner_name,
        variants,
        docs,
        example: schema.example,
        deprecated: schema.deprecated,
        source,
      }),
    )
    return Some(
      Alias({
        name: mb_name,
        target: FieldType::Optional(Named(inner_name)),
        docs,
        example: schema.example,
        deprecated: schema.deprecated,
        source,
      }),
    )
  }
  Some(
    UntaggedEnum({
      name: mb_name,
      variants,
      docs,
      example: schema.example,
      deprecated: schema.deprecated,
      source,
    }),
  )
}
