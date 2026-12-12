// API-surface diff engine between two `IrModel` snapshots (plan 7.8).
// Classifies changes into `Breaking` vs `NonBreaking` for CI gating and
// release-note generation.

///|
/// Classification of an API surface change between two OpenAPI specs.
#derive(Debug, Eq)
pub(all) enum ChangeSeverity {
  /// Breaks existing generated client callers or wire compatibility.
  Breaking
  /// Backwards-compatible addition or widening.
  NonBreaking
}

///|
/// A single classified change detected between two `IrModel` snapshots.
#derive(Debug, Eq)
pub(all) struct ApiChange {
  /// Whether the change is `Breaking` or `NonBreaking`.
  severity : ChangeSeverity
  /// Machine-readable change kind (e.g. `"field-removed"`, `"param-now-required"`).
  kind : String
  /// Affected type, field, operation, or parameter identifier.
  target : String
  /// Human-readable description of the change.
  message : String
}

///|
/// Full API-surface comparison result produced by `diff_ir`.
#derive(Debug, Eq)
pub(all) struct ApiDiff {
  /// All detected changes in deterministic order.
  changes : Array[ApiChange]
}

///|
/// Return only `Breaking` changes.
pub fn ApiDiff::breaking(self : ApiDiff) -> Array[ApiChange] {
  self.changes.filter(c => c.severity is Breaking)
}

///|
/// Return only `NonBreaking` changes.
pub fn ApiDiff::non_breaking(self : ApiDiff) -> Array[ApiChange] {
  self.changes.filter(c => c.severity is NonBreaking)
}

///|
/// True when at least one `Breaking` change was detected.
pub fn ApiDiff::has_breaking(self : ApiDiff) -> Bool {
  self.changes.iter().any(c => c.severity is Breaking)
}

///|
/// True when no API changes were detected.
pub fn ApiDiff::is_empty(self : ApiDiff) -> Bool {
  self.changes.is_empty()
}

///|
/// Format the diff as a human-readable summary report.
pub fn ApiDiff::render_text(self : ApiDiff) -> String {
  if self.changes.is_empty() {
    return "No API surface changes detected."
  }
  let out = StringBuilder()
  let brk = self.breaking()
  let non_brk = self.non_breaking()
  out.write_string(
    "API diff: \{brk.length()} breaking, \{non_brk.length()} non-breaking (\{self.changes.length()} total)\n",
  )
  if !brk.is_empty() {
    out.write_string("\nBreaking changes:\n")
    for c in brk {
      out.write_string("  [BREAKING] \{c.kind} (\{c.target}): \{c.message}\n")
    }
  }
  if !non_brk.is_empty() {
    out.write_string("\nNon-breaking changes:\n")
    for c in non_brk {
      out.write_string(
        "  [NON-BREAKING] \{c.kind} (\{c.target}): \{c.message}\n",
      )
    }
  }
  out.to_string()
}

///|
/// Serialize the diff as a structured JSON object (`breaking`, `non_breaking`, `changes`).
pub fn ApiDiff::to_json(self : ApiDiff) -> @cjson.Json {
  let arr : Array[@cjson.Json] = []
  for c in self.changes {
    let sev = match c.severity {
      Breaking => "breaking"
      NonBreaking => "non-breaking"
    }
    arr.push(
      @cjson.Json::object({
        "severity": @cjson.Json::string(sev),
        "kind": @cjson.Json::string(c.kind),
        "target": @cjson.Json::string(c.target),
        "message": @cjson.Json::string(c.message),
      }),
    )
  }
  @cjson.Json::object({
    "breaking_count": @cjson.Json::number(self.breaking().length().to_double()),
    "non_breaking_count": @cjson.Json::number(
      self.non_breaking().length().to_double(),
    ),
    "has_breaking": @cjson.Json::boolean(self.has_breaking()),
    "changes": @cjson.Json::array(arr),
  })
}

///|
/// Wire-semantic equality for fields (ignores doc comments, examples, and
/// non-structural metadata so documentation edits don't raise false breaks).
fn field_wire_eq(a : FieldIR, b : FieldIR) -> Bool {
  a.wire == b.wire &&
  a.name == b.name &&
  a.type_ == b.type_ &&
  a.presence == b.presence &&
  a.read_only == b.read_only &&
  a.write_only == b.write_only
}

///|
fn payload_wire_eq(a : VariantPayload, b : VariantPayload) -> Bool {
  match (a, b) {
    (Unit, Unit) => true
    (NewType(fa), NewType(fb)) => fa == fb
    (Fields(fsa), Fields(fsb)) => {
      if fsa.length() != fsb.length() {
        return false
      }
      for i in 0..<fsa.length() {
        if !field_wire_eq(fsa[i], fsb[i]) {
          return false
        }
      }
      true
    }
    _ => false
  }
}

///|
fn multipart_part_wire_eq(a : MultipartPartIR, b : MultipartPartIR) -> Bool {
  a.wire == b.wire &&
  a.name == b.name &&
  a.type_ == b.type_ &&
  a.required == b.required &&
  a.is_binary == b.is_binary &&
  a.content_type == b.content_type
}

///|
fn body_wire_eq(a : BodyIR, b : BodyIR) -> Bool {
  match (a, b) {
    (NoBody, NoBody) => true
    (
      Json(fa, content_type=ca, required=ra, ..),
      Json(fb, content_type=cb, required=rb, ..),
    ) => fa == fb && ca == cb && ra == rb
    (
      Binary(content_type=ca, required=ra, ..),
      Binary(content_type=cb, required=rb, ..),
    ) => ca == cb && ra == rb
    (
      Text(content_type=ca, required=ra, ..),
      Text(content_type=cb, required=rb, ..),
    ) => ca == cb && ra == rb
    (Multipart(pa, required=ra, ..), Multipart(pb, required=rb, ..))
    | (FormUrlEncoded(pa, required=ra, ..), FormUrlEncoded(pb, required=rb, ..)) => {
      if ra != rb || pa.length() != pb.length() {
        return false
      }
      for i in 0..<pa.length() {
        if !multipart_part_wire_eq(pa[i], pb[i]) {
          return false
        }
      }
      true
    }
    _ => false
  }
}

///|
fn header_wire_eq(a : HeaderIR, b : HeaderIR) -> Bool {
  a.wire == b.wire &&
  a.name == b.name &&
  a.type_ == b.type_ &&
  a.required == b.required
}

///|
fn diff_record_fields(
  type_name : String,
  old_fields : Array[FieldIR],
  new_fields : Array[FieldIR],
  changes : Array[ApiChange],
) -> Unit {
  let old_map : Map[String, FieldIR] = Map([])
  for f in old_fields {
    old_map[f.wire] = f
  }
  let new_map : Map[String, FieldIR] = Map([])
  for f in new_fields {
    new_map[f.wire] = f
  }
  for f in old_fields {
    let target = "\{type_name}.\{f.wire}"
    match new_map.get(f.wire) {
      None =>
        changes.push({
          severity: Breaking,
          kind: "field-removed",
          target,
          message: "field '\{f.wire}' was removed from \{type_name}",
        })
      Some(nf) => {
        if f.name != nf.name {
          changes.push({
            severity: Breaking,
            kind: "field-renamed",
            target,
            message: "field '\{f.wire}' MoonBit identifier changed from '\{f.name}' to '\{nf.name}'",
          })
        }
        if f.type_ != nf.type_ {
          changes.push({
            severity: Breaking,
            kind: "field-type-changed",
            target,
            message: "field '\{f.wire}' type changed from \{field_type_to_text(f.type_)} to \{field_type_to_text(nf.type_)}",
          })
        }
        if f.presence != nf.presence {
          // Changing a struct field between `T` (Required) and `T?`
          // (Optional/RequiredNullable/OptionalNullable) changes the MoonBit
          // field type and breaks callers. Tightening wire presence (optional ->
          // required or nullable -> non-nullable) also breaks existing payloads.
          let old_wrapped = f.presence.is_optional()
          let new_wrapped = nf.presence.is_optional()
          let sev : ChangeSeverity = if old_wrapped != new_wrapped {
            Breaking
          } else if !f.presence.is_required() && nf.presence.is_required() {
            Breaking
          } else if f.presence.allows_null() && !nf.presence.allows_null() {
            Breaking
          } else {
            NonBreaking
          }
          changes.push({
            severity: sev,
            kind: "field-presence-changed",
            target,
            message: "field '\{f.wire}' presence changed",
          })
        }
      }
    }
  }
  for nf in new_fields {
    if !old_map.contains(nf.wire) {
      let sev : ChangeSeverity = if nf.presence.is_required() {
        Breaking
      } else {
        NonBreaking
      }
      let kind = if nf.presence.is_required() {
        "field-added-required"
      } else {
        "field-added-optional"
      }
      changes.push({
        severity: sev,
        kind,
        target: "\{type_name}.\{nf.wire}",
        message: "field '\{nf.wire}' added to \{type_name}",
      })
    }
  }
}

///|
fn diff_type_defs(
  old_def : TypeDef,
  new_def : TypeDef,
  changes : Array[ApiChange],
) -> Unit {
  let name = old_def.name()
  match (old_def, new_def) {
    (Record(o), Record(n)) =>
      diff_record_fields(name, o.fields, n.fields, changes)
    (StringEnum(o), StringEnum(n)) => {
      if o.open != n.open {
        changes.push({
          severity: Breaking,
          kind: "enum-openness-changed",
          target: name,
          message: "enum '\{name}' open-fallback mode changed",
        })
      } else if o.open && n.open && o.unknown_variant != n.unknown_variant {
        changes.push({
          severity: Breaking,
          kind: "enum-unknown-variant-renamed",
          target: name,
          message: "enum '\{name}' unknown fallback variant renamed",
        })
      }
      let old_wires : Map[String, StringEnumVariant] = Map([])
      for v in o.variants {
        old_wires[v.wire] = v
      }
      let new_wires : Map[String, StringEnumVariant] = Map([])
      for v in n.variants {
        new_wires[v.wire] = v
      }
      for v in o.variants {
        match new_wires.get(v.wire) {
          None =>
            changes.push({
              severity: Breaking,
              kind: "enum-variant-removed",
              target: "\{name}::\{v.name}",
              message: "enum variant '\{v.wire}' removed from \{name}",
            })
          Some(nv) =>
            if v.name != nv.name {
              changes.push({
                severity: Breaking,
                kind: "enum-variant-renamed",
                target: "\{name}::\{v.name}",
                message: "enum variant '\{v.wire}' renamed from \{v.name} to \{nv.name}",
              })
            }
        }
      }
      for v in n.variants {
        if !old_wires.contains(v.wire) {
          let sev : ChangeSeverity = if o.open { NonBreaking } else { Breaking }
          changes.push({
            severity: sev,
            kind: "enum-variant-added",
            target: "\{name}::\{v.name}",
            message: "enum variant '\{v.wire}' added to \{name}",
          })
        }
      }
    }
    (TaggedEnum(o), TaggedEnum(n)) => {
      if o.open != n.open {
        changes.push({
          severity: Breaking,
          kind: "union-openness-changed",
          target: name,
          message: "tagged union '\{name}' open-fallback mode changed",
        })
      } else if o.open && n.open && o.unknown_variant != n.unknown_variant {
        changes.push({
          severity: Breaking,
          kind: "union-unknown-variant-renamed",
          target: name,
          message: "tagged union '\{name}' unknown fallback variant renamed",
        })
      }
      if o.tag_property != n.tag_property {
        changes.push({
          severity: Breaking,
          kind: "union-tag-changed",
          target: name,
          message: "discriminator changed from '\{o.tag_property}' to '\{n.tag_property}'",
        })
      }
      let old_map : Map[String, VariantIR] = Map([])
      for v in o.variants {
        old_map[v.wire_tag] = v
      }
      let new_map : Map[String, VariantIR] = Map([])
      for v in n.variants {
        new_map[v.wire_tag] = v
      }
      for v in o.variants {
        match new_map.get(v.wire_tag) {
          None =>
            changes.push({
              severity: Breaking,
              kind: "union-variant-removed",
              target: "\{name}::\{v.name}",
              message: "tagged union variant '\{v.wire_tag}' removed from \{name}",
            })
          Some(nv) => {
            if v.name != nv.name {
              changes.push({
                severity: Breaking,
                kind: "union-variant-renamed",
                target: "\{name}::\{v.name}",
                message: "tagged union variant '\{v.wire_tag}' renamed from \{v.name} to \{nv.name}",
              })
            }
            if !payload_wire_eq(v.payload, nv.payload) {
              changes.push({
                severity: Breaking,
                kind: "union-variant-payload-changed",
                target: "\{name}::\{v.name}",
                message: "tagged union variant '\{v.wire_tag}' payload changed",
              })
            }
          }
        }
      }
      for v in n.variants {
        if !old_map.contains(v.wire_tag) {
          let sev : ChangeSeverity = if o.open { NonBreaking } else { Breaking }
          changes.push({
            severity: sev,
            kind: "union-variant-added",
            target: "\{name}::\{v.name}",
            message: "tagged union variant '\{v.wire_tag}' added to \{name}",
          })
        }
      }
    }
    (ExternallyTaggedEnum(o), ExternallyTaggedEnum(n)) => {
      if o.open != n.open {
        changes.push({
          severity: Breaking,
          kind: "union-openness-changed",
          target: name,
          message: "externally-tagged union '\{name}' open-fallback mode changed",
        })
      } else if o.open && n.open && o.unknown_variant != n.unknown_variant {
        changes.push({
          severity: Breaking,
          kind: "union-unknown-variant-renamed",
          target: name,
          message: "externally-tagged union '\{name}' unknown fallback variant renamed",
        })
      }
      let old_map : Map[String, ExternalVariantIR] = Map([])
      for v in o.variants {
        old_map[v.wire_tag] = v
      }
      let new_map : Map[String, ExternalVariantIR] = Map([])
      for v in n.variants {
        new_map[v.wire_tag] = v
      }
      for v in o.variants {
        match new_map.get(v.wire_tag) {
          None =>
            changes.push({
              severity: Breaking,
              kind: "union-variant-removed",
              target: "\{name}::\{v.name}",
              message: "externally-tagged union variant '\{v.wire_tag}' removed from \{name}",
            })
          Some(nv) => {
            if v.name != nv.name {
              changes.push({
                severity: Breaking,
                kind: "union-variant-renamed",
                target: "\{name}::\{v.name}",
                message: "externally-tagged union variant '\{v.wire_tag}' renamed from \{v.name} to \{nv.name}",
              })
            }
            if v.payload != nv.payload {
              changes.push({
                severity: Breaking,
                kind: "union-variant-payload-changed",
                target: "\{name}::\{v.name}",
                message: "externally-tagged union variant '\{v.wire_tag}' payload changed",
              })
            }
          }
        }
      }
      for v in n.variants {
        if !old_map.contains(v.wire_tag) {
          let sev : ChangeSeverity = if o.open { NonBreaking } else { Breaking }
          changes.push({
            severity: sev,
            kind: "union-variant-added",
            target: "\{name}::\{v.name}",
            message: "externally-tagged union variant '\{v.wire_tag}' added to \{name}",
          })
        }
      }
    }
    (UntaggedEnum(o), UntaggedEnum(n)) =>
      if o.variants != n.variants {
        changes.push({
          severity: Breaking,
          kind: "untagged-union-changed",
          target: name,
          message: "untagged union branches changed on \{name}",
        })
      }
    (Alias(o), Alias(n)) =>
      if o.target != n.target {
        changes.push({
          severity: Breaking,
          kind: "alias-target-changed",
          target: name,
          message: "alias \{name} target changed from \{field_type_to_text(o.target)} to \{field_type_to_text(n.target)}",
        })
      }
    _ =>
      changes.push({
        severity: Breaking,
        kind: "type-kind-changed",
        target: name,
        message: "type \{name} changed kind",
      })
  }
}

///|
fn diff_operations(
  old_op : OpIR,
  new_op : OpIR,
  changes : Array[ApiChange],
) -> Unit {
  let id = old_op.operation_id
  if old_op.method_name != new_op.method_name {
    changes.push({
      severity: Breaking,
      kind: "op-method-renamed",
      target: id,
      message: "operation '\{id}' MoonBit method renamed from '\{old_op.method_name}' to '\{new_op.method_name}'",
    })
  }
  if old_op.http_method != new_op.http_method || old_op.path != new_op.path {
    changes.push({
      severity: Breaking,
      kind: "op-endpoint-changed",
      target: id,
      message: "endpoint changed from \{old_op.http_method.to_wire()} \{old_op.path} to \{new_op.http_method.to_wire()} \{new_op.path}",
    })
  }
  if !old_op.deprecated && new_op.deprecated {
    changes.push({
      severity: NonBreaking,
      kind: "op-deprecated",
      target: id,
      message: "operation '\{id}' marked deprecated",
    })
  }
  // Parameters
  let old_params : Map[String, ParamIR] = Map([])
  for p in old_op.params {
    old_params[p.location_text() + ":" + p.wire] = p
  }
  let new_params : Map[String, ParamIR] = Map([])
  for p in new_op.params {
    new_params[p.location_text() + ":" + p.wire] = p
  }
  for p in old_op.params {
    let key = p.location_text() + ":" + p.wire
    let target = "\{id}(\{p.wire})"
    match new_params.get(key) {
      None =>
        changes.push({
          severity: Breaking,
          kind: "param-removed",
          target,
          message: "parameter '\{p.wire}' (\{p.location_text()}) removed",
        })
      Some(np) => {
        if p.name != np.name {
          changes.push({
            severity: Breaking,
            kind: "param-renamed",
            target,
            message: "parameter '\{p.wire}' MoonBit label changed from '\{p.name}' to '\{np.name}'",
          })
        }
        if p.type_ != np.type_ {
          changes.push({
            severity: Breaking,
            kind: "param-type-changed",
            target,
            message: "parameter '\{p.wire}' type changed from \{field_type_to_text(p.type_)} to \{field_type_to_text(np.type_)}",
          })
        }
        if p.presence != np.presence {
          if !p.presence.is_required() && np.presence.is_required() {
            changes.push({
              severity: Breaking,
              kind: "param-now-required",
              target,
              message: "parameter '\{p.wire}' changed from optional to required",
            })
          } else if p.presence.is_required() && !np.presence.is_required() {
            changes.push({
              severity: NonBreaking,
              kind: "param-now-optional",
              target,
              message: "parameter '\{p.wire}' changed from required to optional",
            })
          } else {
            let sev : ChangeSeverity = if p.presence.is_optional() !=
              np.presence.is_optional() ||
              (p.presence.allows_null() && !np.presence.allows_null()) {
              Breaking
            } else {
              NonBreaking
            }
            changes.push({
              severity: sev,
              kind: "param-presence-changed",
              target,
              message: "parameter '\{p.wire}' nullability/presence changed",
            })
          }
        }
      }
    }
  }
  for np in new_op.params {
    let key = np.location_text() + ":" + np.wire
    if !old_params.contains(key) {
      let sev : ChangeSeverity = if np.presence.is_required() {
        Breaking
      } else {
        NonBreaking
      }
      let kind = if np.presence.is_required() {
        "param-added-required"
      } else {
        "param-added-optional"
      }
      changes.push({
        severity: sev,
        kind,
        target: "\{id}(\{np.wire})",
        message: "parameter '\{np.wire}' (\{np.location_text()}) added",
      })
    }
  }
  // Request body (wire-semantic comparison so doc/example edits aren't false breaks)
  if !body_wire_eq(old_op.body, new_op.body) {
    let sev : ChangeSeverity = match (old_op.body, new_op.body) {
      (NoBody, Json(_, required=false, ..))
      | (NoBody, Binary(required=false, ..))
      | (NoBody, Text(required=false, ..))
      | (NoBody, Multipart(_, required=false, ..))
      | (NoBody, FormUrlEncoded(_, required=false, ..)) => NonBreaking
      _ => Breaking
    }
    changes.push({
      severity: sev,
      kind: "body-changed",
      target: id,
      message: "request body changed on operation '\{id}'",
    })
  }
  // Responses (status codes, bodies, headers, and single->multi-2xx return shape)
  let old_resps : Map[String, ResponseIR] = Map([])
  let mut old_success_count = 0
  for r in old_op.responses {
    old_resps[r.status_text()] = r
    match r.status {
      Code(c) if c >= 200 && c < 400 => old_success_count += 1
      Wildcard("2XX") | Wildcard("3XX") => old_success_count += 1
      _ => ()
    }
  }
  let new_resps : Map[String, ResponseIR] = Map([])
  let mut new_success_count = 0
  for r in new_op.responses {
    new_resps[r.status_text()] = r
    match r.status {
      Code(c) if c >= 200 && c < 400 => new_success_count += 1
      Wildcard("2XX") | Wildcard("3XX") => new_success_count += 1
      _ => ()
    }
  }
  let success_bucket = (n : Int32) => {
    if n == 0 {
      0
    } else if n == 1 {
      1
    } else {
      2
    }
  }
  if success_bucket(old_success_count) != success_bucket(new_success_count) {
    changes.push({
      severity: Breaking,
      kind: "response-return-shape-changed",
      target: id,
      message: "operation '\{id}' changed success response return shape (\{old_success_count} -> \{new_success_count})",
    })
  }
  for r in old_op.responses {
    let sk = r.status_text()
    match new_resps.get(sk) {
      None =>
        changes.push({
          severity: Breaking,
          kind: "response-removed",
          target: "\{id}:\{sk}",
          message: "response status \{sk} removed from '\{id}'",
        })
      Some(nr) => {
        if r.body_kind != nr.body_kind {
          changes.push({
            severity: Breaking,
            kind: "response-type-changed",
            target: "\{id}:\{sk}",
            message: "response \{sk} body changed on '\{id}'",
          })
        }
        // Diff response headers (changing empty <-> non-empty changes the return
        // type from `T` to `<Op>Response`, and changing header types/presence
        // breaks callers reading the wrapper struct).
        let old_hdrs : Map[String, HeaderIR] = Map([])
        for h in r.headers {
          old_hdrs[h.wire.to_lower()] = h
        }
        let new_hdrs : Map[String, HeaderIR] = Map([])
        for h in nr.headers {
          new_hdrs[h.wire.to_lower()] = h
        }
        for h in r.headers {
          let hk = h.wire.to_lower()
          match new_hdrs.get(hk) {
            None =>
              changes.push({
                severity: Breaking,
                kind: "response-header-removed",
                target: "\{id}:\{sk}:\{h.wire}",
                message: "response header '\{h.wire}' removed from \{sk} response on '\{id}'",
              })
            Some(nh) =>
              if !header_wire_eq(h, nh) {
                changes.push({
                  severity: Breaking,
                  kind: "response-header-changed",
                  target: "\{id}:\{sk}:\{h.wire}",
                  message: "response header '\{h.wire}' changed on \{sk} response of '\{id}'",
                })
              }
          }
        }
        for nh in nr.headers {
          let hk = nh.wire.to_lower()
          if !old_hdrs.contains(hk) {
            changes.push({
              severity: Breaking,
              kind: "response-header-added",
              target: "\{id}:\{sk}:\{nh.wire}",
              message: "response header '\{nh.wire}' added to \{sk} response on '\{id}'",
            })
          }
        }
      }
    }
  }
  for nr in new_op.responses {
    let sk = nr.status_text()
    if !old_resps.contains(sk) {
      let is_success = match nr.status {
        Code(c) => c >= 200 && c < 400
        Wildcard("2XX") | Wildcard("3XX") => true
        _ => false
      }
      let is_ws_upgrade = nr.status is Code(101)
      let sev : ChangeSeverity = if is_ws_upgrade ||
        (is_success && old_success_count >= 2) {
        // Switching an HTTP operation to WebSocket (101) or adding a variant to
        // an existing closed multi-2xx response enum is breaking.
        Breaking
      } else {
        NonBreaking
      }
      changes.push({
        severity: sev,
        kind: "response-added",
        target: "\{id}:\{sk}",
        message: "response status \{sk} added to '\{id}'",
      })
    }
  }
}

///|
/// Build a collision-free operation lookup map keyed by `operation_id` when
/// unique, falling back to `operation_id@METHOD:path` when duplicate
/// `operation_id`s appear in the same spec.
fn index_operations(ops : Array[OpIR]) -> Array[(String, OpIR)] {
  let counts : Map[String, Int32] = Map([])
  for op in ops {
    counts[op.operation_id] = counts.get(op.operation_id).unwrap_or(0) + 1
  }
  let out : Array[(String, OpIR)] = []
  for op in ops {
    let key = if counts.get(op.operation_id).unwrap_or(0) > 1 {
      "\{op.operation_id}@\{op.http_method.to_wire()}:\{op.path}"
    } else {
      op.operation_id
    }
    out.push((key, op))
  }
  out
}

///|
/// Compare two `IrModel` snapshots and return all classified API-surface
/// changes (`Breaking` vs `NonBreaking`).
pub fn diff_ir(old_ir : IrModel, new_ir : IrModel) -> ApiDiff {
  let changes : Array[ApiChange] = []
  // 1. Operations
  let old_indexed = index_operations(old_ir.operations())
  let new_indexed = index_operations(new_ir.operations())
  let old_ops : Map[String, OpIR] = Map([])
  for pair in old_indexed {
    old_ops[pair.0] = pair.1
  }
  let new_ops : Map[String, OpIR] = Map([])
  for pair in new_indexed {
    new_ops[pair.0] = pair.1
  }
  for pair in old_indexed {
    let (key, op) = pair
    match new_ops.get(key) {
      None =>
        changes.push({
          severity: Breaking,
          kind: "op-removed",
          target: op.operation_id,
          message: "operation '\{op.operation_id}' (\{op.http_method.to_wire()} \{op.path}) removed",
        })
      Some(new_op) => diff_operations(op, new_op, changes)
    }
  }
  for pair in new_indexed {
    let (key, op) = pair
    if !old_ops.contains(key) {
      changes.push({
        severity: NonBreaking,
        kind: "op-added",
        target: op.operation_id,
        message: "operation '\{op.operation_id}' (\{op.http_method.to_wire()} \{op.path}) added",
      })
    }
  }
  // 2. Types
  let old_defs : Map[String, TypeDef] = Map([])
  for d in old_ir.defs() {
    old_defs[d.name()] = d
  }
  let new_defs : Map[String, TypeDef] = Map([])
  for d in new_ir.defs() {
    new_defs[d.name()] = d
  }
  for d in old_ir.defs() {
    match new_defs.get(d.name()) {
      None =>
        changes.push({
          severity: Breaking,
          kind: "type-removed",
          target: d.name(),
          message: "type '\{d.name()}' removed",
        })
      Some(nd) => diff_type_defs(d, nd, changes)
    }
  }
  for d in new_ir.defs() {
    if !old_defs.contains(d.name()) {
      changes.push({
        severity: NonBreaking,
        kind: "type-added",
        target: d.name(),
        message: "type '\{d.name()}' added",
      })
    }
  }
  { changes, }
}
