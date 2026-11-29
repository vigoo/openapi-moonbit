// End-to-end library tests for Phase 7 Batch 3: 7.8 (`x-moonbit-*` overrides
// and API-surface diffing) and 7.9 (stable root facade, `Pipeline`, `IrVisitor`,
// `IrHooks`, and file post-processing hooks).

///|
priv struct CountingVisitor {
  mut types : Int32
  mut fields : Int32
  mut ops : Int32
  mut params : Int32
}

///|
impl @ir.IrVisitor for CountingVisitor with fn visit_type(self, _def) {
  self.types += 1
}

///|
impl @ir.IrVisitor for CountingVisitor with fn visit_field(self, _owner, _field) {
  self.fields += 1
}

///|
impl @ir.IrVisitor for CountingVisitor with fn visit_operation(self, _op) {
  self.ops += 1
}

///|
impl @ir.IrVisitor for CountingVisitor with fn visit_param(self, _op_id, _param) {
  self.params += 1
}

///|
test "7.8 x-moonbit-* overrides rename types/fields/ops/params, set groups/open, and ignore items" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: ExtDemo, version: 1.0.0 }
    #|paths:
    #|  /items/{itemId}:
    #|    get:
    #|      operationId: rawGetItem
    #|      x-moonbit-name: fetch_item
    #|      x-moonbit-group: catalog
    #|      x-moonbit-deprecated-message: Use fetch_item_v2 instead
    #|      deprecated: true
    #|      parameters:
    #|        - name: itemId
    #|          in: path
    #|          required: true
    #|          x-moonbit-name: id
    #|          schema: { type: string }
    #|      responses:
    #|        '200':
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: '#/components/schemas/RawItem'
    #|  /internal/debug:
    #|    get:
    #|      operationId: debugEndpoint
    #|      x-moonbit-ignore: true
    #|      responses: { '200': { description: ok } }
    #|components:
    #|  schemas:
    #|    RawItem:
    #|      type: object
    #|      x-moonbit-name: CatalogItem
    #|      required: [id]
    #|      properties:
    #|        id:
    #|          type: string
    #|          x-moonbit-name: item_id
    #|        secret_debug:
    #|          type: string
    #|          x-moonbit-ignore: true
    #|    Status:
    #|      type: string
    #|      x-moonbit-open: true
    #|      enum: [active, paused]
  let loaded = @openapi_to_moonbit.load_yaml(yaml)
  let ir = @openapi_to_moonbit.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  // Ignored operation excluded
  assert_eq(ir.operations().length(), 1)
  let op = ir.operations()[0]
  assert_eq(op.method_name, "fetch_item")
  assert_eq(op.group, "catalog")
  assert_eq(op.params[0].name, "id")
  assert_true(op.docs.iter().any(d => d.contains("Use fetch_item_v2 instead")))
  // Type renamed, field renamed, optional ignored field omitted
  match ir.def("CatalogItem") {
    Some(@ir.Record(r)) => {
      assert_eq(r.fields.length(), 1)
      assert_eq(r.fields[0].name, "item_id")
      assert_eq(r.fields[0].wire, "id")
    }
    _ => fail("expected CatalogItem record")
  }
  // x-moonbit-open: true overrides closed default
  match ir.def("Status") {
    Some(@ir.StringEnum(e)) => {
      assert_true(e.open)
      assert_eq(e.unknown_variant, Some("Unknown"))
    }
    _ => fail("expected open StringEnum Status")
  }
}

///|
test "7.8 diff_specs classifies breaking vs non-breaking API changes" {
  let old_yaml =
    #|openapi: 3.0.3
    #|info: { title: API, version: 1.0.0 }
    #|paths:
    #|  /users:
    #|    get:
    #|      operationId: listUsers
    #|      responses:
    #|        '200':
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema: { $ref: '#/components/schemas/User' }
    #|  /legacy:
    #|    delete:
    #|      operationId: deleteLegacy
    #|      responses: { '204': { description: done } }
    #|components:
    #|  schemas:
    #|    User:
    #|      type: object
    #|      required: [id]
    #|      properties:
    #|        id: { type: string }
    #|        bio: { type: string }
  let new_yaml =
    #|openapi: 3.0.3
    #|info: { title: API, version: 2.0.0 }
    #|paths:
    #|  /users:
    #|    get:
    #|      operationId: listUsers
    #|      parameters:
    #|        - name: limit
    #|          in: query
    #|          required: false
    #|          schema: { type: integer }
    #|      responses:
    #|        '200':
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema: { $ref: '#/components/schemas/User' }
    #|  /health:
    #|    get:
    #|      operationId: health
    #|      responses: { '200': { description: ok } }
    #|components:
    #|  schemas:
    #|    User:
    #|      type: object
    #|      required: [id]
    #|      properties:
    #|        id: { type: string }
    #|        bio: { type: string }
    #|        nickname: { type: string }
  let diff = @openapi_to_moonbit.diff_specs(old_yaml, new_yaml)
  assert_true(diff.has_breaking())
  let brk_kinds = diff.breaking().map(c => c.kind)
  let non_brk_kinds = diff.non_breaking().map(c => c.kind)
  assert_true(brk_kinds.contains("op-removed"))
  assert_true(non_brk_kinds.contains("op-added"))
  assert_true(non_brk_kinds.contains("param-added-optional"))
  assert_true(non_brk_kinds.contains("field-added-optional"))
  assert_true(diff.render_text().contains("[BREAKING] op-removed"))
  assert_true(diff.to_json().stringify().contains("\"has_breaking\":true"))
}

///|
test "7.9 Pipeline, IrVisitor, IrHooks, and post-process hooks work end-to-end" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: PipeDemo, version: 1.0.0 }
    #|paths:
    #|  /ping:
    #|    get:
    #|      operationId: ping
    #|      parameters:
    #|        - name: q
    #|          in: query
    #|          schema: { type: string }
    #|      responses:
    #|        '200':
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema: { $ref: '#/components/schemas/Pong' }
    #|  /drop:
    #|    get:
    #|      operationId: dropMe
    #|      responses: { '200': { description: ok } }
    #|components:
    #|  schemas:
    #|    Pong:
    #|      type: object
    #|      required: [ok]
    #|      properties:
    #|        ok: { type: boolean }
  let overlay =
    #|overlay: 1.0.0
    #|info: { title: Patch, version: 1.0.0 }
    #|actions:
    #|  - target: $.info
    #|    update:
    #|      title: Overlaid API
  let hooks : @ir.IrHooks = {
    ..@ir.IrHooks::empty(),
    map_operation: Some(op => {
      if op.operation_id == "dropMe" {
        None
      } else {
        Some(op)
      }
    }),
  }
  let pipe = @openapi_to_moonbit.Pipeline::from_yaml(yaml)
    .with_overlay_yaml(overlay)
    .with_ir_hooks(hooks)
    .with_post_process(files => {
      let out = files.copy()
      out.push({ path: "EXTRA_MARKER.txt", content: "custom-hook\n", })
      out
    })
  let (_, ir) = pipe.build_ir()
  assert_eq(ir.info().title, "Overlaid API")
  assert_eq(ir.operations().length(), 1)
  let v : CountingVisitor = { types: 0, fields: 0, ops: 0, params: 0, }
  ir.walk(v)
  assert_eq(v.types, 1)
  assert_eq(v.fields, 1)
  assert_eq(v.ops, 1)
  assert_eq(v.params, 1)
  let proj = pipe.generate()
  assert_true(proj.manifest.contains("EXTRA_MARKER.txt"))
  assert_true(
    proj.files
    .iter()
    .any(f => f.path == "EXTRA_MARKER.txt" && f.content == "custom-hook\n"),
  )
}
