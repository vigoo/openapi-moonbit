// Direction-aware `readOnly` / `writeOnly` type splitting pass (plan 7.2).
//
// When a schema transitively contains `readOnly` or `writeOnly` fields:
// - If used in BOTH request and response positions, keep the response-facing
//   view on `T` (omitting `writeOnly` fields) and synthesize `<T>Request`
//   (omitting `readOnly` fields and rewriting nested split references) for
//   request positions.
// - If used ONLY in responses, omit `writeOnly` fields from `T`.
// - If used ONLY in requests, omit `readOnly` fields from `T`.
// - If no schema in the spec uses `readOnly`/`writeOnly`, this pass is a fast
//   O(N) no-op with zero changes to emitted types.

///|
fn collect_ft_names(ft : FieldType, out : Array[String]) -> Unit {
  match ft {
    Named(n) => out.push(n)
    List(inner) | MapTo(inner) | Optional(inner) => collect_ft_names(inner, out)
    Prim(_) | JsonValue => ()
  }
}

///|
fn rewrite_ft_names(ft : FieldType, mapping : Map[String, String]) -> FieldType {
  match ft {
    Named(n) =>
      match mapping.get(n) {
        Some(renamed) => Named(renamed)
        None => ft
      }
    List(inner) => List(rewrite_ft_names(inner, mapping))
    MapTo(inner) => MapTo(rewrite_ft_names(inner, mapping))
    Optional(inner) => Optional(rewrite_ft_names(inner, mapping))
    Prim(_) | JsonValue => ft
  }
}

///|
fn def_direct_refs(def : TypeDef, for_write? : Bool) -> Array[String] {
  let out : Array[String] = []
  let keep_field = (f : FieldIR) => {
    match for_write {
      Some(true) => !f.read_only
      Some(false) => !f.write_only
      None => true
    }
  }
  match def {
    Record(r) =>
      for f in r.fields {
        if keep_field(f) {
          collect_ft_names(f.type_, out)
        }
      }
    TaggedEnum(t) =>
      for v in t.variants {
        match v.payload {
          Unit => ()
          NewType(ft) => collect_ft_names(ft, out)
          Fields(fs) =>
            for f in fs {
              if keep_field(f) {
                collect_ft_names(f.type_, out)
              }
            }
        }
      }
    ExternallyTaggedEnum(u) =>
      for v in u.variants {
        match v.payload {
          Some(ft) => collect_ft_names(ft, out)
          None => ()
        }
      }
    UntaggedEnum(u) =>
      for v in u.variants {
        collect_ft_names(v.type_, out)
      }
    Alias(a) => collect_ft_names(a.target, out)
    StringEnum(_) => ()
  }
  out
}

///|
fn project_fields(
  fields : Array[FieldIR],
  for_write~ : Bool,
  name_map : Map[String, String],
) -> Array[FieldIR] {
  let out : Array[FieldIR] = []
  for f in fields {
    if for_write && f.read_only {
      continue
    }
    if !for_write && f.write_only {
      continue
    }
    out.push({ ..f, type_: rewrite_ft_names(f.type_, name_map), })
  }
  out
}

///|
fn project_def(
  def : TypeDef,
  new_name : String,
  for_write~ : Bool,
  name_map : Map[String, String],
) -> TypeDef {
  match def {
    Record(r) => {
      let projected = project_fields(r.fields, for_write~, name_map)
      let dropped = projected.length() != r.fields.length()
      Record({
        ..r,
        name: new_name,
        fields: projected,
        example: if for_write || dropped {
          None
        } else {
          r.example
        },
      })
    }
    TaggedEnum(t) => {
      let variants : Array[VariantIR] = []
      let mut dropped = false
      for v in t.variants {
        let payload = match v.payload {
          Unit => VariantPayload::Unit
          NewType(ft) => VariantPayload::NewType(rewrite_ft_names(ft, name_map))
          Fields(fs) => {
            let projected = project_fields(fs, for_write~, name_map)
            if projected.length() != fs.length() {
              dropped = true
            }
            if projected.is_empty() {
              VariantPayload::Unit
            } else {
              VariantPayload::Fields(projected)
            }
          }
        }
        variants.push({ ..v, payload, })
      }
      TaggedEnum({
        ..t,
        name: new_name,
        variants,
        example: if for_write || dropped {
          None
        } else {
          t.example
        },
      })
    }
    ExternallyTaggedEnum(u) => {
      let variants = u.variants.map(v => {
        let payload = match v.payload {
          Some(ft) => Some(rewrite_ft_names(ft, name_map))
          None => None
        }
        { ..v, payload, }
      })
      ExternallyTaggedEnum({ ..u, name: new_name, variants, example: None, })
    }
    UntaggedEnum(u) => {
      let variants = u.variants.map(v => {
        ..v,
        type_: rewrite_ft_names(v.type_, name_map),
      })
      UntaggedEnum({ ..u, name: new_name, variants, example: None, })
    }
    Alias(a) =>
      Alias({
        ..a,
        name: new_name,
        target: rewrite_ft_names(a.target, name_map),
        example: None,
      })
    StringEnum(s) => StringEnum({ ..s, name: new_name, })
  }
}

///|
fn IrBuilder::split_read_write_types(self : IrBuilder) -> Unit {
  // Fast exit if no field anywhere has `read_only` or `write_only`.
  let direct_ro : Map[String, Bool] = Map([])
  let direct_wo : Map[String, Bool] = Map([])
  let mut any_access = false
  for def in self.defs {
    let mut ro = false
    let mut wo = false
    match def {
      Record(r) =>
        for f in r.fields {
          if f.read_only {
            ro = true
          }
          if f.write_only {
            wo = true
          }
        }
      TaggedEnum(t) =>
        for v in t.variants {
          match v.payload {
            Fields(fs) =>
              for f in fs {
                if f.read_only {
                  ro = true
                }
                if f.write_only {
                  wo = true
                }
              }
            _ => ()
          }
        }
      _ => ()
    }
    if ro {
      direct_ro[def.name()] = true
      any_access = true
    }
    if wo {
      direct_wo[def.name()] = true
      any_access = true
    }
  }
  if !any_access {
    return
  }

  // Transitive propagation of has_ro / has_wo across type references.
  let has_ro : Map[String, Bool] = Map([])
  let has_wo : Map[String, Bool] = Map([])
  for k, v in direct_ro {
    has_ro[k] = v
  }
  for k, v in direct_wo {
    has_wo[k] = v
  }
  let mut changed = true
  while changed {
    changed = false
    for def in self.defs {
      let name = def.name()
      for dep in def_direct_refs(def) {
        if has_ro.get(dep).unwrap_or(false) &&
          !has_ro.get(name).unwrap_or(false) {
          has_ro[name] = true
          changed = true
        }
        if has_wo.get(dep).unwrap_or(false) &&
          !has_wo.get(name).unwrap_or(false) {
          has_wo[name] = true
          changed = true
        }
      }
    }
  }

  // Compute reachability from request vs response positions.
  let req_used : Map[String, Bool] = Map([])
  let resp_used : Map[String, Bool] = Map([])
  let mark_reachable = (
    seed : Array[String],
    target : Map[String, Bool],
    for_write : Bool,
  ) => {
    let stack = seed.copy()
    while !stack.is_empty() {
      let cur = stack.pop().unwrap()
      if target.contains(cur) {
        continue
      }
      target[cur] = true
      match self.types.get(cur) {
        Some(def) =>
          for dep in def_direct_refs(def, for_write~) {
            if !target.contains(dep) {
              stack.push(dep)
            }
          }
        None => ()
      }
    }
  }
  let req_seeds : Array[String] = []
  let resp_seeds : Array[String] = []
  for op in self.operations {
    for p in op.params {
      collect_ft_names(p.type_, req_seeds)
    }
    match op.body {
      Json(ft, ..) => collect_ft_names(ft, req_seeds)
      Multipart(parts, ..) | FormUrlEncoded(parts, ..) =>
        for part in parts {
          collect_ft_names(part.type_, req_seeds)
        }
      Text(..) | Binary(..) | NoBody => ()
    }
    for r in op.responses {
      match r.type_ {
        Some(ft) => collect_ft_names(ft, resp_seeds)
        None => ()
      }
      for h in r.headers {
        collect_ft_names(h.type_, resp_seeds)
      }
    }
  }
  mark_reachable(req_seeds, req_used, true)
  mark_reachable(resp_seeds, resp_used, false)

  // Decide which types need a split `<T>Request` twin vs in-place projection.
  let write_map : Map[String, String] = Map([])
  let empty_map : Map[String, String] = Map([])
  for def in self.defs {
    let name = def.name()
    let ro = has_ro.get(name).unwrap_or(false)
    let wo = has_wo.get(name).unwrap_or(false)
    if !ro && !wo {
      continue
    }
    let in_req = req_used.get(name).unwrap_or(false)
    let in_resp = resp_used.get(name).unwrap_or(false)
    if in_req && in_resp {
      let req_name = self.type_namer.unique_type(name + "Request")
      write_map[name] = req_name
    }
  }

  // Apply projections & synthesize `<T>Request` defs.
  let extra_defs : Array[TypeDef] = []
  for i in 0..<self.defs.length() {
    let def = self.defs[i]
    let name = def.name()
    let ro = has_ro.get(name).unwrap_or(false)
    let wo = has_wo.get(name).unwrap_or(false)
    if !ro && !wo {
      continue
    }
    let in_req = req_used.get(name).unwrap_or(false)
    let in_resp = resp_used.get(name).unwrap_or(false)
    if in_req && in_resp {
      let req_name = write_map.get(name).unwrap()
      let read_def = project_def(def, name, for_write=false, empty_map)
      let write_def = project_def(def, req_name, for_write=true, write_map)
      self.defs[i] = read_def
      self.types[name] = read_def
      extra_defs.push(write_def)
    } else if in_req && !in_resp {
      let write_def = project_def(def, name, for_write=true, write_map)
      self.defs[i] = write_def
      self.types[name] = write_def
    } else if in_resp && !in_req {
      let read_def = project_def(def, name, for_write=false, empty_map)
      self.defs[i] = read_def
      self.types[name] = read_def
    }
  }
  for d in extra_defs {
    self.add_def(d)
  }

  // Rewrite operation request parameter and body types to use `<T>Request`.
  if !write_map.is_empty() {
    for i in 0..<self.operations.length() {
      let op = self.operations[i]
      let new_params = op.params.map(p => {
        ..p,
        type_: rewrite_ft_names(p.type_, write_map),
      })
      let new_body = match op.body {
        Json(ft, content_type~, required~, docs~) =>
          BodyIR::Json(
            rewrite_ft_names(ft, write_map),
            content_type~,
            required~,
            docs~,
          )
        Multipart(parts, required~, docs~) =>
          BodyIR::Multipart(
            parts.map(pt => {
              ..pt,
              type_: rewrite_ft_names(pt.type_, write_map),
            }),
            required~,
            docs~,
          )
        FormUrlEncoded(parts, required~, docs~) =>
          BodyIR::FormUrlEncoded(
            parts.map(pt => {
              ..pt,
              type_: rewrite_ft_names(pt.type_, write_map),
            }),
            required~,
            docs~,
          )
        Text(..) | Binary(..) | NoBody => op.body
      }
      self.operations[i] = { ..op, params: new_params, body: new_body, }
    }
  }
}
