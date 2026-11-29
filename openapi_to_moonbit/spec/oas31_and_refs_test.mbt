// Unit tests for Phase 7.1 (OpenAPI 3.1) and Phase 7.6 (shared $ref components,
// external $ref bundling, multi-spec merging, and OpenAPI Overlays 1.0).

///|
test "OAS 3.1: type arrays, const, examples, $ref siblings, boolean schemas, optional paths" {
  let yaml =
    #|openapi: 3.1.0
    #|jsonSchemaDialect: https://json-schema.org/draft/2020-12/schema
    #|info:
    #|  title: OAS31 Demo
    #|  version: 1.0.0
    #|webhooks:
    #|  orderCreated:
    #|    post:
    #|      operationId: onOrderCreated
    #|      responses:
    #|        '200':
    #|          description: ok
    #|components:
    #|  schemas:
    #|    NullableStr:
    #|      type: [string, "null"]
    #|      examples: ["hello", "world"]
    #|    StrOrInt:
    #|      type: [string, integer]
    #|    ConstTag:
    #|      const: "v1"
    #|    AnyBool: true
    #|    NeverBool: false
    #|    RefWithSibling:
    #|      $ref: '#/components/schemas/NullableStr'
    #|      description: Overridden description in 3.1
    #|      nullable: true
  let loaded = @spec.load_yaml(yaml)
  assert_false(loaded.diags.has_errors())
  assert_eq(loaded.diags.length(), 0)
  assert_eq(
    loaded.doc.json_schema_dialect,
    Some("https://json-schema.org/draft/2020-12/schema"),
  )
  assert_eq(loaded.doc.paths.length(), 0)
  assert_eq(loaded.doc.webhooks.length(), 1)
  let comps = loaded.doc.components.unwrap()
  assert_eq(comps.schemas.length(), 6)
  // NullableStr -> type_ = Some("string"), nullable = true, examples = ["hello", "world"]
  match comps.schemas[0].1 {
    @spec.Item(s) => {
      assert_eq(s.type_, Some("string"))
      assert_eq(s.types, ["string", "null"])
      assert_true(s.nullable)
      assert_eq(s.examples.length(), 2)
      assert_eq(s.example, Some(@spec.Str("hello")))
    }
    _ => fail("expected Item for NullableStr")
  }
  // StrOrInt -> type_ = None, types = ["string", "integer"]
  match comps.schemas[1].1 {
    @spec.Item(s) => {
      assert_eq(s.type_, None)
      assert_eq(s.types, ["string", "integer"])
      assert_false(s.nullable)
    }
    _ => fail("expected Item for StrOrInt")
  }
  // RefWithSibling -> no W-ref-siblings warning in OAS 3.1, description preserved
  match comps.schemas[5].1 {
    @spec.Ref(t) => {
      assert_eq(t.ref_, "#/components/schemas/NullableStr")
      assert_eq(t.description, Some("Overridden description in 3.1"))
      assert_eq(t.siblings.length(), 2)
    }
    _ => fail("expected Ref for RefWithSibling")
  }
}

///|
test "external $ref bundling resolves relative paths, fragments, and nested refs" {
  let main_yaml =
    #|openapi: 3.0.3
    #|info:
    #|  title: Main
    #|  version: 1.0.0
    #|paths:
    #|  /items:
    #|    get:
    #|      operationId: listItems
    #|      parameters:
    #|        - $ref: './common.yaml#/components/parameters/Limit'
    #|      responses:
    #|        '200':
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: './models/item.yaml'
  let common_yaml =
    #|components:
    #|  parameters:
    #|    Limit:
    #|      name: limit
    #|      in: query
    #|      schema:
    #|        type: integer
    #|  schemas:
    #|    Meta:
    #|      type: object
    #|      properties:
    #|        tag:
    #|          type: string
  let item_yaml =
    #|type: object
    #|required: [id]
    #|properties:
    #|  id:
    #|    type: string
    #|  meta:
    #|    $ref: '../common.yaml#/components/schemas/Meta'
  let files : Map[String, String] = Map([
    ("specs/common.yaml", common_yaml),
    ("specs/models/item.yaml", item_yaml),
  ])
  let diags = @spec.Diagnostics::new()
  let (root, _) = @spec.parse_yaml_source(main_yaml)
  let bundled = @spec.bundle_external_refs(
    root,
    base_uri="specs/main.yaml",
    uri => {
      match files.get(uri) {
        Some(txt) => txt
        None => raise @spec.SpecError("missing file: \{uri}")
      }
    },
    diags,
  )
  let loaded = @spec.load_node(bundled, pre_diags=diags)
  assert_false(loaded.diags.has_errors())
  let comps = loaded.doc.components.unwrap()
  assert_eq(comps.parameters.length(), 1)
  assert_eq(comps.parameters[0].0, "Limit")
  assert_eq(comps.schemas.length(), 2)
}

///|
test "multi-spec merge combines paths and components and flags conflicts" {
  let doc1_yaml =
    #|openapi: 3.0.3
    #|info: { title: A, version: 1.0.0 }
    #|paths:
    #|  /users:
    #|    get:
    #|      operationId: listUsers
    #|      responses: { '200': { description: ok } }
    #|components:
    #|  schemas:
    #|    Shared: { type: string }
  let doc2_yaml =
    #|openapi: 3.0.3
    #|info: { title: B, version: 1.0.0 }
    #|paths:
    #|  /orders:
    #|    get:
    #|      operationId: listOrders
    #|      responses: { '200': { description: ok } }
    #|components:
    #|  schemas:
    #|    Shared: { type: string }
    #|    Order: { type: object, properties: { id: { type: string } } }
  let (n1, _) = @spec.parse_yaml_source(doc1_yaml)
  let (n2, _) = @spec.parse_yaml_source(doc2_yaml)
  let diags = @spec.Diagnostics::new()
  let merged = @spec.merge_documents([n1, n2], diags)
  let loaded = @spec.load_node(merged, pre_diags=diags)
  assert_false(loaded.diags.has_errors())
  assert_eq(loaded.doc.paths.length(), 2)
  assert_eq(loaded.doc.components.unwrap().schemas.length(), 2)

  // Conflicting schema definition emits E-merge-conflict
  let conflict_yaml =
    #|openapi: 3.0.3
    #|info: { title: C, version: 1.0.0 }
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Shared: { type: integer }
  let (n3, _) = @spec.parse_yaml_source(conflict_yaml)
  let diags2 = @spec.Diagnostics::new()
  let _ = @spec.merge_documents([n1, n3], diags2)
  assert_true(diags2.has_errors())
  assert_true(diags2.copy_items().iter().any(d => d.code == "E-merge-conflict"))
}

///|
test "OpenAPI Overlay 1.0 updates and removes via JSONPath" {
  let spec_yaml =
    #|openapi: 3.0.3
    #|info:
    #|  title: Original
    #|  version: 1.0.0
    #|tags:
    #|  - name: public
    #|  - name: internal
    #|paths:
    #|  /keep:
    #|    get:
    #|      operationId: keepOp
    #|      responses: { '200': { description: ok } }
    #|  /drop:
    #|    get:
    #|      operationId: dropOp
    #|      responses: { '200': { description: ok } }
  let overlay_yaml =
    #|overlay: 1.0.0
    #|info:
    #|  title: Clean up spec
    #|  version: 1.0.0
    #|actions:
    #|  - target: $.info
    #|    update:
    #|      title: Patched API
    #|      description: Added by overlay
    #|  - target: $.paths['/drop']
    #|    remove: true
    #|  - target: $.tags[?(@.name == 'internal')]
    #|    remove: true
    #|  - target: $.paths.*.get
    #|    update:
    #|      summary: Updated summary
  let (doc_node, _) = @spec.parse_yaml_source(spec_yaml)
  let (ov_node, _) = @spec.parse_yaml_source(overlay_yaml)
  let diags = @spec.Diagnostics::new()
  let patched = @spec.apply_overlay(doc_node, ov_node, diags)
  let loaded = @spec.load_node(patched, pre_diags=diags)
  assert_false(loaded.diags.has_errors())
  assert_eq(loaded.doc.info.title, "Patched API")
  assert_eq(loaded.doc.info.description, Some("Added by overlay"))
  assert_eq(loaded.doc.paths.length(), 1)
  assert_eq(loaded.doc.paths[0].0, "/keep")
  assert_eq(
    loaded.doc.paths[0].1.operations[0].1.summary,
    Some("Updated summary"),
  )
  assert_eq(loaded.doc.tags.length(), 1)
  assert_eq(loaded.doc.tags[0].name, "public")
}
