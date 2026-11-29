// IR tests for Phase 7.1 (OpenAPI 3.1: anyOf, not, type arrays, const, type: null)
// and Phase 7.6 (shared $ref parameters, requestBodies, responses, headers, pathItems).

///|
test "IR lowers OAS 3.1 anyOf, multi-type arrays, const tagged unions, and not" {
  let yaml =
    #|openapi: 3.1.0
    #|info: { title: OAS31 IR, version: 1.0.0 }
    #|paths: {}
    #|components:
    #|  schemas:
    #|    NullableInt:
    #|      anyOf:
    #|        - type: integer
    #|          format: int32
    #|        - type: "null"
    #|    StrOrNum:
    #|      type: [string, integer]
    #|    ConstUnion:
    #|      anyOf:
    #|        - type: object
    #|          required: [kind, value]
    #|          properties:
    #|            kind: { const: "text" }
    #|            value: { type: string }
    #|        - type: object
    #|          required: [kind, count]
    #|          properties:
    #|            kind: { const: "num" }
    #|            count: { type: integer }
    #|    ShapeAnyOf:
    #|      anyOf:
    #|        - type: string
    #|        - type: boolean
    #|    NonAdminName:
    #|      type: string
    #|      not:
    #|        const: "admin"
    #|    OnlyNull:
    #|      type: "null"
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())

  // NullableInt -> Alias(Optional(Prim(Int("int32"))))
  match ir.def("NullableInt") {
    Some(@ir.Alias(a)) =>
      assert_eq(a.target, @ir.Optional(@ir.Prim(@ir.Int("int32"))))
    _ => fail("expected Alias for NullableInt")
  }
  // StrOrNum -> UntaggedEnum with String and Integer variants
  match ir.def("StrOrNum") {
    Some(@ir.UntaggedEnum(u)) => {
      assert_eq(u.variants.length(), 2)
      assert_eq(u.variants[0].name, "String")
      assert_eq(u.variants[1].name, "Integer")
    }
    _ => fail("expected UntaggedEnum for StrOrNum")
  }
  // ConstUnion -> TaggedEnum dispatched on `kind`
  match ir.def("ConstUnion") {
    Some(@ir.TaggedEnum(t)) => {
      assert_eq(t.tag_property, "kind")
      assert_eq(t.variants.length(), 2)
      assert_eq(t.variants[0].wire_tag, "text")
      assert_eq(t.variants[1].wire_tag, "num")
    }
    _ => fail("expected TaggedEnum for ConstUnion")
  }
  // ShapeAnyOf -> UntaggedEnum(String, Boolean)
  match ir.def("ShapeAnyOf") {
    Some(@ir.UntaggedEnum(u)) => assert_eq(u.variants.length(), 2)
    _ => fail("expected UntaggedEnum for ShapeAnyOf")
  }
  // NonAdminName -> String alias with `not` doc note
  match ir.def("NonAdminName") {
    Some(@ir.Alias(a)) => {
      assert_eq(a.target, @ir.Prim(@ir.Str("")))
      assert_true(a.docs.iter().any(d => d.contains("not")))
    }
    _ => fail("expected Alias for NonAdminName")
  }
  // OnlyNull -> Optional(JsonValue)
  match ir.def("OnlyNull") {
    Some(@ir.Alias(a)) => assert_eq(a.target, @ir.Optional(@ir.JsonValue))
    _ => fail("expected Alias for OnlyNull")
  }
}

///|
test "IR resolves shared $ref parameters, requestBodies, responses, headers, pathItems, and securitySchemes" {
  let yaml =
    #|openapi: 3.1.0
    #|info: { title: Refs, version: 1.0.0 }
    #|paths:
    #|  /widgets/{id}:
    #|    $ref: '#/components/pathItems/WidgetById'
    #|components:
    #|  securitySchemes:
    #|    PrimaryBearer:
    #|      type: http
    #|      scheme: bearer
    #|    AliasBearer:
    #|      $ref: '#/components/securitySchemes/PrimaryBearer'
    #|  parameters:
    #|    WidgetId:
    #|      name: id
    #|      in: path
    #|      required: true
    #|      schema: { type: string }
    #|    PageLimit:
    #|      name: limit
    #|      in: query
    #|      schema: { type: integer }
    #|  requestBodies:
    #|    WidgetBody:
    #|      required: true
    #|      content:
    #|        application/json:
    #|          schema:
    #|            $ref: '#/components/schemas/Widget'
    #|  headers:
    #|    ETagHeader:
    #|      required: true
    #|      schema: { type: string }
    #|  responses:
    #|    WidgetOk:
    #|      description: ok
    #|      headers:
    #|        ETag:
    #|          $ref: '#/components/headers/ETagHeader'
    #|      content:
    #|        application/json:
    #|          schema:
    #|            $ref: '#/components/schemas/Widget'
    #|  pathItems:
    #|    WidgetById:
    #|      parameters:
    #|        - $ref: '#/components/parameters/WidgetId'
    #|      put:
    #|        operationId: updateWidget
    #|        parameters:
    #|          - $ref: '#/components/parameters/PageLimit'
    #|        requestBody:
    #|          $ref: '#/components/requestBodies/WidgetBody'
    #|        responses:
    #|          '200':
    #|            $ref: '#/components/responses/WidgetOk'
    #|  schemas:
    #|    Widget:
    #|      type: object
    #|      required: [name]
    #|      properties:
    #|        name: { type: string }
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  assert_eq(ir.security_schemes().length(), 2)
  assert_eq(ir.operations().length(), 1)
  let op = ir.operations()[0]
  assert_eq(op.operation_id, "updateWidget")
  assert_eq(op.params.length(), 2)
  assert_eq(op.params[0].wire, "id")
  assert_eq(op.params[1].wire, "limit")
  assert_true(op.body is @ir.Json(@ir.Named("Widget"), required=true, ..))
  assert_eq(op.responses.length(), 1)
  assert_eq(op.responses[0].headers.length(), 1)
  assert_eq(op.responses[0].headers[0].wire, "ETag")
}
