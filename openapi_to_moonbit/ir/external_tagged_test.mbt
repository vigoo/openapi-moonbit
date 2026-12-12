// IR tests for externally-tagged single-key oneOf/anyOf enums (Rust serde /
// Golem 1.6 OpenAPI 3.1.0) — issue #1.

///|
test "externally-tagged all-object and mixed const+object oneOf enums (issue #1)" {
  let yaml =
    #|openapi: "3.1.0"
    #|info:
    #|  title: Golem 1.6
    #|  version: "1.6.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    GeoPoint:
    #|      type: object
    #|      required: [lat, lon]
    #|      properties:
    #|        lat:
    #|          type: number
    #|        lon:
    #|          type: number
    #|    Input_ApiError:
    #|      title: ApiError
    #|      oneOf:
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Forbidden]
    #|          properties:
    #|            Forbidden:
    #|              type: string
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [NotFound]
    #|          properties:
    #|            NotFound:
    #|              type: string
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Validation]
    #|          properties:
    #|            Validation:
    #|              type: string
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Conflict]
    #|          properties:
    #|            Conflict:
    #|              type: string
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Upstream]
    #|          properties:
    #|            Upstream:
    #|              type: string
    #|    Input_StringPatch:
    #|      title: StringPatch
    #|      oneOf:
    #|        - const: Keep
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              type: string
    #|        - const: Clear
    #|    GeoPointPatch:
    #|      oneOf:
    #|        - type: string
    #|          enum: [Keep]
    #|        - type: object
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              $ref: "#/components/schemas/GeoPoint"
    #|        - type: string
    #|          enum: [Clear]
    #|
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_eq(ir.diags().length(), 0)
  inspect(
    @ir.type_def_to_text(ir.def("InputApiError").unwrap()),
    content="external_tagged InputApiError {Forbidden(String) | NotFound(String) | Validation(String) | Conflict(String) | Upstream(String)}",
  )
  inspect(
    @ir.type_def_to_text(ir.def("InputStringPatch").unwrap()),
    content="external_tagged InputStringPatch {Keep | Set(String) | Clear}",
  )
  inspect(
    @ir.type_def_to_text(ir.def("GeoPointPatch").unwrap()),
    content="external_tagged GeoPointPatch {Keep | Set(GeoPoint) | Clear}",
  )
}

///|
test "externally-tagged edge cases: 2-branch mixed, grouped enum, anyOf, nullable, all-const, inline, recursive, $ref, open" {
  let yaml =
    #|openapi: "3.1.0"
    #|info:
    #|  title: EdgeCases
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    TwoBranchPatch:
    #|      oneOf:
    #|        - type: string
    #|          enum: [Clear]
    #|        - type: object
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              type: string
    #|    SchemarsGrouped:
    #|      oneOf:
    #|        - type: string
    #|          enum: [Keep, Clear]
    #|        - type: object
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              type: integer
    #|    AnyOfExt:
    #|      anyOf:
    #|        - const: Empty
    #|        - type: object
    #|          required: [Value]
    #|          properties:
    #|            Value:
    #|              type: [string, "null"]
    #|    NullablePatch:
    #|      oneOf:
    #|        - const: Keep
    #|        - type: object
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              type: string
    #|        - type: "null"
    #|    AllConst:
    #|      oneOf:
    #|        - const: Alpha
    #|        - const: Beta
    #|    RecursiveExpr:
    #|      oneOf:
    #|        - const: Unit
    #|        - type: object
    #|          required: [Not]
    #|          properties:
    #|            Not:
    #|              $ref: "#/components/schemas/RecursiveExpr"
    #|        - type: object
    #|          required: [Moved]
    #|          properties:
    #|            Moved:
    #|              type: object
    #|              required: [x, y]
    #|              properties:
    #|                x: { type: integer }
    #|                y: { type: integer }
    #|    OpenCollision:
    #|      x-moonbit-open: true
    #|      oneOf:
    #|        - const: Unknown
    #|        - type: object
    #|          required: [Known]
    #|          properties:
    #|            Known: { type: string }
    #|    RefBranchA:
    #|      type: object
    #|      required: [by_id]
    #|      properties:
    #|        by_id: { type: string }
    #|    RefBranchB:
    #|      type: object
    #|      required: [by_email]
    #|      properties:
    #|        by_email: { type: string }
    #|    RefUnion:
    #|      oneOf:
    #|        - $ref: "#/components/schemas/RefBranchA"
    #|        - $ref: "#/components/schemas/RefBranchB"
    #|    InlineHolder:
    #|      type: object
    #|      required: [patch]
    #|      properties:
    #|        patch:
    #|          oneOf:
    #|            - const: Keep
    #|            - type: object
    #|              required: [Set]
    #|              properties:
    #|                Set: { type: boolean }
    #|
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_eq(ir.diags().length(), 0)
  // 2-branch mixed must become ExternallyTaggedEnum, NOT UntaggedEnum(String | Object)
  inspect(
    @ir.type_def_to_text(ir.def("TwoBranchPatch").unwrap()),
    content="external_tagged TwoBranchPatch {Clear | Set(String)}",
  )
  inspect(
    @ir.type_def_to_text(ir.def("SchemarsGrouped").unwrap()),
    content="external_tagged SchemarsGrouped {Keep | Clear | Set(Int32)}",
  )
  inspect(
    @ir.type_def_to_text(ir.def("AnyOfExt").unwrap()),
    content="external_tagged AnyOfExt {Empty | Value(String?)}",
  )
  inspect(
    @ir.type_def_to_text(ir.def("NullablePatch").unwrap()),
    content="alias NullablePatch = NullablePatchValue?",
  )
  inspect(
    @ir.type_def_to_text(ir.def("NullablePatchValue").unwrap()),
    content="external_tagged NullablePatchValue {Keep | Set(String)}",
  )
  // All-const lowers to StringEnum (gets to_wire())
  inspect(
    @ir.type_def_to_text(ir.def("AllConst").unwrap()),
    content="enum AllConst {Alpha | Beta}",
  )
  // Recursive + inline struct variant promotion
  inspect(
    @ir.type_def_to_text(ir.def("RecursiveExpr").unwrap()),
    content="external_tagged RecursiveExpr {Unit | Not(RecursiveExpr) | Moved(RecursiveExprMoved)}",
  )
  inspect(
    @ir.type_def_to_text(ir.def("RecursiveExprMoved").unwrap()),
    content="record RecursiveExprMoved {x: Int32! y: Int32!}",
  )
  // Open union avoids colliding with `Unknown` variant
  inspect(
    @ir.type_def_to_text(ir.def("OpenCollision").unwrap()),
    content="external_tagged OpenCollision {Unknown | Known(String) ..(UnknownValue)}",
  )
  // $ref single-key branches
  inspect(
    @ir.type_def_to_text(ir.def("RefUnion").unwrap()),
    content="external_tagged RefUnion {ById[\"by_id\"](String) | ByEmail[\"by_email\"](String)}",
  )
  // Inline property promotion
  inspect(
    @ir.type_def_to_text(ir.def("InlineHolderPatch").unwrap()),
    content="external_tagged InlineHolderPatch {Keep | Set(Bool)}",
  )
}

///|
test "non-externally-tagged unions stay untagged or emit W-untagged-union without hard errors" {
  let yaml =
    #|openapi: "3.1.0"
    #|info:
    #|  title: NonExt
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    DupKey:
    #|      oneOf:
    #|        - type: object
    #|          required: [val]
    #|          properties:
    #|            val: { type: string }
    #|        - type: object
    #|          required: [val]
    #|          properties:
    #|            val: { type: integer }
    #|    OptionalKey:
    #|      oneOf:
    #|        - type: object
    #|          properties:
    #|            a: { type: string }
    #|        - type: object
    #|          properties:
    #|            b: { type: string }
    #|    FreeStringOrObj:
    #|      oneOf:
    #|        - type: string
    #|        - type: object
    #|          required: [a]
    #|          properties:
    #|            a: { type: string }
    #|    Color:
    #|      type: string
    #|      enum: [red, green]
    #|    CustomRgb:
    #|      type: object
    #|      required: [rgb]
    #|      properties:
    #|        rgb: { type: string }
    #|    NamedEnumOrObj:
    #|      oneOf:
    #|        - $ref: "#/components/schemas/Color"
    #|        - $ref: "#/components/schemas/CustomRgb"
    #|
  let loaded = @spec.load_yaml(yaml, mode=@spec.Lenient)
  let ir = @ir.build_ir(loaded)
  // No hard E-union errors; DupKey and OptionalKey produce W-untagged-union warnings
  assert_false(ir.diags().has_errors())
  let msgs = ir.diags().messages().join("\n")
  assert_true(msgs.contains("W-untagged-union"))
  assert_false(msgs.contains("E-union"))
  inspect(
    @ir.type_def_to_text(ir.def("DupKey").unwrap()),
    content="alias DupKey = Json",
  )
  inspect(
    @ir.type_def_to_text(ir.def("OptionalKey").unwrap()),
    content="alias OptionalKey = Json",
  )
  // Arbitrary string + object stays UntaggedEnum
  assert_true(ir.def("FreeStringOrObj") is Some(@ir.UntaggedEnum(_)))
  // Named multi-value StringEnum $ref + object $ref stays UntaggedEnum
  assert_true(ir.def("NamedEnumOrObj") is Some(@ir.UntaggedEnum(_)))
}

///|
test "externally-tagged enum supports readOnly/writeOnly splitting, diff_ir, and IrModel::transform" {
  let old_yaml =
    #|openapi: "3.1.0"
    #|info: { title: SplitAndDiff, version: "1.0.0" }
    #|paths:
    #|  /users:
    #|    post:
    #|      operationId: updateUser
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: "#/components/schemas/UserPatch"
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/UserPatch"
    #|components:
    #|  schemas:
    #|    User:
    #|      type: object
    #|      required: [id, name]
    #|      properties:
    #|        id:
    #|          type: string
    #|          readOnly: true
    #|        name:
    #|          type: string
    #|    UserPatch:
    #|      oneOf:
    #|        - const: Keep
    #|        - type: object
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              $ref: "#/components/schemas/User"
    #|
  let new_yaml =
    #|openapi: "3.1.0"
    #|info: { title: SplitAndDiff, version: "2.0.0" }
    #|paths:
    #|  /users:
    #|    post:
    #|      operationId: updateUser
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: "#/components/schemas/UserPatch"
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/UserPatch"
    #|components:
    #|  schemas:
    #|    User:
    #|      type: object
    #|      required: [id, name]
    #|      properties:
    #|        id:
    #|          type: string
    #|          readOnly: true
    #|        name:
    #|          type: string
    #|    UserPatch:
    #|      oneOf:
    #|        - const: Keep
    #|        - type: object
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              $ref: "#/components/schemas/User"
    #|        - const: Clear
    #|
  let old_ir = @ir.build_ir(@spec.load_yaml(old_yaml))
  // Split pass synthesized UserRequest and UserPatchRequest
  inspect(
    @ir.type_def_to_text(old_ir.def("UserPatch").unwrap()),
    content="external_tagged UserPatch {Keep | Set(User)}",
  )
  inspect(
    @ir.type_def_to_text(old_ir.def("UserPatchRequest").unwrap()),
    content="external_tagged UserPatchRequest {Keep | Set(UserRequest)}",
  )
  // Transform renaming User -> Account rewrites UserPatch payload reference
  let transformed = old_ir.transform({
    ..@ir.IrHooks::empty(),
    map_def: Some(def => {
      match def {
        @ir.Record(r) if r.name == "User" =>
          Some(@ir.Record({ ..r, name: "Account", }))
        other => Some(other)
      }
    }),
  })
  inspect(
    @ir.type_def_to_text(transformed.def("UserPatch").unwrap()),
    content="external_tagged UserPatch {Keep | Set(Account)}",
  )
  // Diff: adding Clear to closed ExternallyTaggedEnum is Breaking
  let new_ir = @ir.build_ir(@spec.load_yaml(new_yaml))
  let diff_closed = @ir.diff_ir(old_ir, new_ir)
  assert_true(diff_closed.has_breaking())
  assert_true(
    diff_closed.breaking().iter().any(c => c.kind == "union-variant-added"),
  )
  // Diff: adding Clear to open ExternallyTaggedEnum is NonBreaking
  let open_opts : @ir.IrOptions = {
    ..@ir.IrOptions::default(),
    open_tagged_unions: true,
  }
  let old_open = @ir.build_ir(@spec.load_yaml(old_yaml), options=open_opts)
  let new_open = @ir.build_ir(@spec.load_yaml(new_yaml), options=open_opts)
  let diff_open = @ir.diff_ir(old_open, new_open)
  assert_false(diff_open.has_breaking())
  assert_true(
    diff_open.non_breaking().iter().any(c => c.kind == "union-variant-added"),
  )
}

///|
test "adversarial externally-tagged cases: branch order independence, $defs refs, special wire tags, non-string const, open additionalProperties" {
  let yaml =
    #|openapi: "3.1.0"
    #|info: { title: Adversarial, version: "1.0.0" }
    #|paths: {}
    #|$defs:
    #|  DefBranchA:
    #|    type: object
    #|    additionalProperties: false
    #|    required: [FromDefA]
    #|    properties:
    #|      FromDefA: { type: string }
    #|  DefBranchB:
    #|    const: FromDefB
    #|components:
    #|  schemas:
    #|    ConstPayloadsBeforeUnit:
    #|      oneOf:
    #|        - type: object
    #|          required: [First]
    #|          properties:
    #|            First: { const: "x" }
    #|        - type: object
    #|          required: [Second]
    #|          properties:
    #|            Second: { const: "y" }
    #|        - const: None
    #|    DefsExternallyTagged:
    #|      oneOf:
    #|        - $ref: "#/$defs/DefBranchA"
    #|        - $ref: "#/$defs/DefBranchB"
    #|    SpecialWireTags:
    #|      oneOf:
    #|        - const: "foo-bar"
    #|        - type: object
    #|          required: ["foo_bar"]
    #|          properties:
    #|            foo_bar: { type: string }
    #|        - const: "200"
    #|        - type: object
    #|          required: ["type"]
    #|          properties:
    #|            type: { type: integer }
    #|    NonStringConst:
    #|      oneOf:
    #|        - const: true
    #|        - type: object
    #|          required: [Custom]
    #|          properties:
    #|            Custom: { type: string }
    #|    OpenAdditionalProps:
    #|      oneOf:
    #|        - type: object
    #|          additionalProperties: true
    #|          required: [A]
    #|          properties:
    #|            A: { type: string }
    #|        - type: object
    #|          additionalProperties: true
    #|          required: [B]
    #|          properties:
    #|            B: { type: string }
    #|
  let loaded = @spec.load_yaml(yaml, mode=@spec.Lenient)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  // Order-independent: const-valued object branches before a unit branch still succeed
  assert_true(
    ir.def("ConstPayloadsBeforeUnit") is Some(@ir.ExternallyTaggedEnum(_)),
  )
  // OAS 3.1 #/$defs/... branches work cleanly
  inspect(
    @ir.type_def_to_text(ir.def("DefsExternallyTagged").unwrap()),
    content="external_tagged DefsExternallyTagged {FromDefA(String) | FromDefB}",
  )
  // Colliding PascalCase names (foo-bar / foo_bar), numeric ("200"), and keyword ("type")
  inspect(
    @ir.type_def_to_text(ir.def("SpecialWireTags").unwrap()),
    content="external_tagged SpecialWireTags {FooBar[\"foo-bar\"] | FooBar2[\"foo_bar\"](String) | V200[\"200\"] | Type[\"type\"](Int32)}",
  )
  // Non-string const and additionalProperties: true are NOT misclassified
  assert_false(ir.def("NonStringConst") is Some(@ir.ExternallyTaggedEnum(_)))
  assert_false(
    ir.def("OpenAdditionalProps") is Some(@ir.ExternallyTaggedEnum(_)),
  )
}
