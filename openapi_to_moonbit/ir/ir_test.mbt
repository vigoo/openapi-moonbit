// Phase 3 fixture tests: census coverage (plan 3.1–3.9) and regression tests
// for every Phase 3 bug fix.

///|
fn load_golem(text : String) -> @ir.IrModel raise @spec.SpecError {
  let loaded = @spec.load_yaml(text)
  @ir.build_ir(loaded, options={
    open_string_enums: true,
    open_tagged_unions: false,
    global_tags: ["RegistryService"],
  })
}

///|
test "record fields with 4-state presence, defaults, examples, and formats (3.1/3.2)" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    Task:
      #|      type: object
      #|      example:
      #|        id: "00000000-0000-0000-0000-000000000000"
      #|      required:
      #|        - id
      #|        - ownerId
      #|      properties:
      #|        id:
      #|          type: string
      #|          format: uuid
      #|        ownerId:
      #|          type: string
      #|          nullable: true
      #|        retryCount:
      #|          type: integer
      #|          format: uint32
      #|          default: 3
      #|        shortFlag:
      #|          type: char
      #|          nullable: true
      #|          example: "v"
      #|        tags:
      #|          type: array
      #|          items:
      #|            type: array
      #|            items:
      #|              type: string
      #|        nestedMap:
      #|          type: object
      #|          additionalProperties:
      #|            type: object
      #|            additionalProperties:
      #|              type: integer
      #|              format: uint64
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  let defs = model.defs()
  inspect(defs.length(), content="1")
  inspect(
    @ir.type_def_to_text(defs[0]),
    content="record Task {id: Uuid! owner_id: String!? retry_count: Int(uint32) short_flag: Char? tags: [[String]] nested_map: {{Int(uint64)}}}",
  )
  match defs[0] {
    @ir.Record(r) => {
      inspect(r.example is Some(_), content="true")
      inspect(r.fields[2].default is Some(_), content="true")
      inspect(r.fields[3].example is Some(_), content="true")
      inspect(r.fields[3].presence is @ir.OptionalNullable, content="true")
    }
    _ => fail("expected record")
  }
}

///|
test "encoding A: discriminator folds allOf + plain-object wrappers and collapses Empty to Unit" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    Empty:
      #|      type: object
      #|      properties: {}
      #|    Payload:
      #|      type: object
      #|      required: [x]
      #|      properties:
      #|        x:
      #|          type: string
      #|    State:
      #|      type: object
      #|      discriminator:
      #|        propertyName: op
      #|        mapping:
      #|          clear: "#/components/schemas/State_Clear"
      #|          set: "#/components/schemas/State_Set"
      #|          active: "#/components/schemas/State_Active"
      #|      oneOf:
      #|        - $ref: "#/components/schemas/State_Clear"
      #|        - $ref: "#/components/schemas/State_Set"
      #|        - $ref: "#/components/schemas/State_Active"
      #|    State_Clear:
      #|      description: Clears the value.
      #|      allOf:
      #|        - type: object
      #|          properties:
      #|            op:
      #|              type: string
      #|              enum: [clear]
      #|          required: [op]
      #|        - $ref: "#/components/schemas/Empty"
      #|    State_Set:
      #|      description: Sets a new value.
      #|      type: object
      #|      required: [op, value]
      #|      properties:
      #|        op:
      #|          type: string
      #|          enum: [set]
      #|        value:
      #|          $ref: "#/components/schemas/Payload"
      #|    State_Active:
      #|      allOf:
      #|        - type: object
      #|          properties:
      #|            op:
      #|              type: string
      #|              enum: [active]
      #|          required: [op]
      #|        - $ref: "#/components/schemas/Payload"
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  match model.def("State") {
    Some(@ir.TaggedEnum(u)) => {
      inspect(u.tag_property, content="op")
      inspect(u.variants.length(), content="3")
      // Clear: allOf[$ref Empty] collapses to Unit and keeps wrapper doc
      inspect(u.variants[0].name, content="Clear")
      inspect(u.variants[0].payload is @ir.Unit, content="true")
      inspect(u.variants[0].docs.length(), content="1")
      // Set: plain-object wrapper preserves `value: Payload` (not dropped to Unit!)
      inspect(u.variants[1].name, content="Set")
      match u.variants[1].payload {
        @ir.Fields(fs) => {
          inspect(fs.length(), content="1")
          inspect(fs[0].wire, content="value")
          inspect(@ir.field_type_to_text(fs[0].type_), content="Payload")
        }
        _ => fail("expected Set variant to preserve inline value field")
      }
      // Active: allOf[$ref Payload] -> NewType(Named("Payload"))
      inspect(u.variants[2].name, content="Active")
      match u.variants[2].payload {
        @ir.NewType(ft) =>
          inspect(@ir.field_type_to_text(ft), content="Payload")
        _ => fail("expected Active NewType")
      }
    }
    _ => fail("expected TaggedEnum State")
  }
}

///|
test "encoding B: inline members, clean promotion names, and untagged structural unions" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    ExternalValue:
      #|      type: object
      #|      oneOf:
      #|        - type: object
      #|          required: [kind, value]
      #|          properties:
      #|            kind:
      #|              type: string
      #|              enum: [f64]
      #|            value:
      #|              oneOf:
      #|                - type: number
      #|                - type: object
      #|                  required: [$float]
      #|                  properties:
      #|                    $float:
      #|                      type: string
      #|                      enum: [nan, positive-infinity]
      #|        - type: object
      #|          required: [kind]
      #|          properties:
      #|            kind:
      #|              type: string
      #|              enum: [empty]
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  // Clean index-independent promotion name (no `ComponentsSchemas...OneOf0`!)
  match model.def("ExternalValueF64Value") {
    Some(@ir.UntaggedEnum(u)) => {
      inspect(u.variants.length(), content="2")
      inspect(u.variants[0].name, content="Number")
      inspect(@ir.field_type_to_text(u.variants[0].type_), content="Double")
      inspect(u.variants[1].name, content="Object")
    }
    _ => fail("expected UntaggedEnum ExternalValueF64Value")
  }
  for d in model.defs() {
    inspect(d.name().contains("OneOf"), content="false")
    inspect(d.name().contains("ComponentsSchemas"), content="false")
  }
}

///|
test "inline allOf single-$ref unwraps cleanly without spurious alias or T??" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    StreamSpec:
      #|      type: object
      #|      properties:
      #|        name:
      #|          type: string
      #|    CommandBody:
      #|      type: object
      #|      properties:
      #|        stdin:
      #|          allOf:
      #|            - $ref: "#/components/schemas/StreamSpec"
      #|            - nullable: true
      #|            - description: Optional stdin stream.
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  // No spurious CommandBodyStdin alias created
  inspect(model.defs().length(), content="2")
  match model.def("CommandBody") {
    Some(@ir.Record(r)) => {
      inspect(@ir.field_type_to_text(r.fields[0].type_), content="StreamSpec")
      inspect(r.fields[0].presence is @ir.OptionalNullable, content="true")
      debug_inspect(r.fields[0].docs, content="[\"Optional stdin stream.\"]")
    }
    _ => fail("expected record CommandBody")
  }
}

///|
test "allOf multi-$ref merging, required overrides, and field collision uniquification" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    A:
      #|      type: object
      #|      properties:
      #|        id:
      #|          type: string
      #|        type:
      #|          type: string
      #|    B:
      #|      type: object
      #|      properties:
      #|        type_:
      #|          type: integer
      #|        extra:
      #|          type: boolean
      #|    Combined:
      #|      allOf:
      #|        - $ref: "#/components/schemas/A"
      #|        - $ref: "#/components/schemas/B"
      #|        - required: [id]
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  match model.def("Combined") {
    Some(@ir.Record(r)) => {
      inspect(r.fields.length(), content="4")
      // `id` promoted to Required by `{required: [id]}`
      inspect(r.fields[0].presence is @ir.Required, content="true")
      // `type` and `type_` both sanitize to `type_` -> uniquified to `type_` and `type_2`
      inspect(r.fields[1].name, content="type_")
      inspect(r.fields[2].name, content="type_2")
    }
    _ => fail("expected merged record Combined")
  }
}

///|
test "component-level map, array, nullable, and bare $ref alias (Bug 1.6)" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    StringMap:
      #|      type: object
      #|      additionalProperties:
      #|        type: string
      #|    IdList:
      #|      type: array
      #|      items:
      #|        type: string
      #|        format: uuid
      #|    MaybeCount:
      #|      type: integer
      #|      format: int64
      #|      nullable: true
      #|    RefAlias:
      #|      $ref: "#/components/schemas/IdList"
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  inspect(
    @ir.type_def_to_text(model.def("StringMap").unwrap()),
    content="alias StringMap = {String}",
  )
  inspect(
    @ir.type_def_to_text(model.def("IdList").unwrap()),
    content="alias IdList = [Uuid]",
  )
  inspect(
    @ir.type_def_to_text(model.def("MaybeCount").unwrap()),
    content="alias MaybeCount = Int(int64)?",
  )
  inspect(
    @ir.type_def_to_text(model.def("RefAlias").unwrap()),
    content="alias RefAlias = IdList",
  )
}

///|
test "string enum avoids Unknown collision and escapes keyword values" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    InvocationStatus:
      #|      type: string
      #|      enum: [unknown, pending, complete, await]
      #|    AgentStatus:
      #|      type: string
      #|      enum: [Running, Failed]
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  match model.def("InvocationStatus") {
    Some(@ir.StringEnum(e)) => {
      inspect(e.variants[0].name, content="Unknown")
      inspect(e.variants[0].wire, content="unknown")
      // Fallback must NOT collide with `Unknown`!
      debug_inspect(e.unknown_variant, content="Some(\"UnknownValue\")")
    }
    _ => fail("expected InvocationStatus")
  }
  match model.def("AgentStatus") {
    Some(@ir.StringEnum(e)) =>
      debug_inspect(e.unknown_variant, content="Some(\"Unknown\")")
    _ => fail("expected AgentStatus")
  }
}

///|
test "dangling $ref, tag disagreement, duplicate wire tags, and empty enum produce diagnostics" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    UsesMissing:
      #|      type: object
      #|      properties:
      #|        x:
      #|          $ref: "#/components/schemas/DoesNotExist"
      #|    BadTagUnion:
      #|      oneOf:
      #|        - type: object
      #|          required: [kind]
      #|          properties:
      #|            kind:
      #|              type: string
      #|              enum: [a]
      #|        - type: object
      #|          required: [type]
      #|          properties:
      #|            type:
      #|              type: string
      #|              enum: [b]
      #|    DupTagUnion:
      #|      oneOf:
      #|        - type: object
      #|          required: [kind]
      #|          properties:
      #|            kind:
      #|              type: string
      #|              enum: [same]
      #|        - type: object
      #|          required: [kind]
      #|          properties:
      #|            kind:
      #|              type: string
      #|              enum: [same]
      #|    EmptyEnum:
      #|      type: string
      #|      enum: [1, 2]
      #|
    ),
  )
  let msgs = model.diags().messages().join("\n")
  inspect(msgs.contains("E-dangling-ref"), content="true")
  inspect(msgs.contains("tags on \"type\", expected \"kind\""), content="true")
  inspect(msgs.contains("duplicate oneOf wire tag \"same\""), content="true")
  inspect(msgs.contains("E-enum"), content="true")
}

///|
test "operations: param Namer collisions, JSON > multipart priority, Binary, param merge dedup" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths:
      #|  /items/{id}:
      #|    parameters:
      #|      - name: id
      #|        in: path
      #|        required: true
      #|        schema:
      #|          type: string
      #|    post:
      #|      operationId: type
      #|      parameters:
      #|        - name: id
      #|          in: path
      #|          required: true
      #|          schema:
      #|            type: string
      #|            format: uuid
      #|        - name: id
      #|          in: query
      #|          schema:
      #|            type: string
      #|        - name: body
      #|          in: header
      #|          schema:
      #|            type: string
      #|      requestBody:
      #|        required: true
      #|        content:
      #|          multipart/form-data:
      #|            schema:
      #|              $ref: "#/components/schemas/UploadForm"
      #|          application/json; charset=utf-8:
      #|            schema:
      #|              $ref: "#/components/schemas/ItemBody"
      #|      responses:
      #|        "200":
      #|          description: OK
      #|          content:
      #|            application/octet-stream: {}
      #|  /upload:
      #|    post:
      #|      operationId: upload_bin
      #|      requestBody:
      #|        required: true
      #|        content:
      #|          application/octet-stream: {}
      #|      responses:
      #|        "204":
      #|          description: No Content
      #|components:
      #|  schemas:
      #|    ItemBody:
      #|      type: object
      #|      properties:
      #|        name:
      #|          type: string
      #|    UploadForm:
      #|      type: object
      #|      properties:
      #|        file:
      #|          type: string
      #|          format: binary
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  let ops = model.operations()
  inspect(ops.length(), content="2")
  // Keyword operationId escaped to `type_`
  inspect(ops[0].method_name, content="type_")
  // Path-item `id` deduplicated by op-level `id` (uuid); query `id` -> `id2`; header `body` -> `body2`
  inspect(ops[0].params.length(), content="3")
  inspect(ops[0].params[0].name, content="id")
  inspect(@ir.field_type_to_text(ops[0].params[0].type_), content="Uuid")
  inspect(ops[0].params[1].name, content="id2")
  inspect(ops[0].params[2].name, content="body2")
  // JSON preferred over multipart even though multipart was listed first
  inspect(ops[0].body is @ir.Json(_, ..), content="true")
  // octet-stream response without schema still classifies as Binary
  inspect(ops[0].responses[0].body_kind is @ir.Binary, content="true")
  // Binary request body supported
  inspect(ops[1].body is @ir.Binary(..), content="true")
  inspect(ops[1].responses[0].body_kind is @ir.Empty, content="true")
}

///|
test "tag grouping picks least-common non-global tag (3.8)" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths:
      #|  /a:
      #|    get:
      #|      operationId: a1
      #|      tags: [RegistryService, Account]
      #|      responses:
      #|        "200":
      #|          description: OK
      #|  /b:
      #|    get:
      #|      operationId: b1
      #|      tags: [RegistryService, Account, Card]
      #|      responses:
      #|        "200":
      #|          description: OK
      #|  /c:
      #|    get:
      #|      operationId: c1
      #|      tags: [RegistryService]
      #|      responses:
      #|        "200":
      #|          description: OK
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  let ops = model.operations()
  inspect(ops[0].group, content="Account")
  inspect(ops[1].group, content="Card")
  inspect(ops[2].group, content="RegistryService")
}

///|
test "recursive schemas terminate cleanly" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    Node:
      #|      type: object
      #|      required: [children]
      #|      properties:
      #|        children:
      #|          type: array
      #|          items:
      #|            $ref: "#/components/schemas/Node"
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  match model.def("Node") {
    Some(@ir.Record(r)) =>
      inspect(@ir.field_type_to_text(r.fields[0].type_), content="[Node]")
    _ => fail("expected Node")
  }
}

///|
test "allOf with inline non-object scalar lowers to alias instead of empty record" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: BoxLike
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    FileMini:
      #|      type: object
      #|      required: [id, sequence_id]
      #|      properties:
      #|        id:
      #|          type: string
      #|        sequence_id:
      #|          allOf:
      #|            - type: string
      #|              nullable: true
      #|              example: "3"
      #|        tags:
      #|          allOf:
      #|            - type: array
      #|              items:
      #|                type: string
      #|            - description: File tags
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  match model.def("FileMiniSequenceId") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="String?")
    _ => fail("expected FileMiniSequenceId alias")
  }
  match model.def("FileMiniTags") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="[String]")
    _ => fail("expected FileMiniTags alias")
  }
}

///|
test "nullable component record and string enum wrap in Optional alias and still merge via allOf" {
  let model = load_golem(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: PlaidLike
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    PlaidError:
      #|      type: object
      #|      nullable: true
      #|      required: [error_code]
      #|      properties:
      #|        error_code:
      #|          type: string
      #|    NullableStatus:
      #|      type: string
      #|      nullable: true
      #|      enum: [active, closed]
      #|    Item:
      #|      type: object
      #|      required: [error, status]
      #|      properties:
      #|        error:
      #|          $ref: "#/components/schemas/PlaidError"
      #|        status:
      #|          $ref: "#/components/schemas/NullableStatus"
      #|    ExtendedError:
      #|      allOf:
      #|        - $ref: "#/components/schemas/PlaidError"
      #|        - type: object
      #|          properties:
      #|            request_id:
      #|              type: string
      #|
    ),
  )
  inspect(model.diags().length(), content="0")
  match model.def("PlaidError") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="PlaidErrorValue?")
    _ => fail("expected PlaidError nullable alias")
  }
  match model.def("PlaidErrorValue") {
    Some(@ir.Record(r)) => inspect(r.fields.length(), content="1")
    _ => fail("expected PlaidErrorValue record")
  }
  match model.def("NullableStatus") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="NullableStatusValue?")
    _ => fail("expected NullableStatus nullable alias")
  }
  match model.def("ExtendedError") {
    Some(@ir.Record(r)) => inspect(r.fields.length(), content="2")
    _ => fail("expected ExtendedError merged record")
  }
}

///|
test "batch-2 corpus fixes: enum dedup, mixed/int enums, int64 bound inference, 204 empty, array without items" {
  let model = load_golem(
    (
      #|openapi: "3.1.0"
      #|info:
      #|  title: Batch2Fixes
      #|  version: "1"
      #|paths:
      #|  /items/{id}:
      #|    delete:
      #|      operationId: deleteItem
      #|      parameters:
      #|        - name: id
      #|          in: path
      #|          required: true
      #|          schema:
      #|            type: string
      #|      responses:
      #|        "204":
      #|          description: No content
      #|          content:
      #|            application/json:
      #|              schema: {}
      #|components:
      #|  schemas:
      #|    DupEnum:
      #|      type: string
      #|      enum: [integration, webhook, integration, webhook]
      #|    SafeInt:
      #|      type: integer
      #|      minimum: -9007199254740991
      #|      maximum: 9007199254740991
      #|    U64Bound:
      #|      type: integer
      #|      minimum: 0
      #|      maximum: 18446744073709551615
      #|    MixedEnum:
      #|      enum: [false, "maybe", true]
      #|    IntEnum:
      #|      enum: [1, 2, 3]
      #|    UntypedArray:
      #|      type: array
      #|    Discount:
      #|      type: object
      #|      properties:
      #|        recur:
      #|          type: boolean
      #|
    ),
  )
  // Duplicate enum wires deduplicated to 2 variants
  match model.def("DupEnum") {
    Some(@ir.StringEnum(e)) => inspect(e.variants.length(), content="2")
    _ => fail("expected DupEnum StringEnum")
  }
  // JS safe integer bounds infer Int64; UInt64 upper bound infers UInt64
  match model.def("SafeInt") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="Int(int64)")
    _ => fail("expected SafeInt alias")
  }
  match model.def("U64Bound") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="Int(uint64)")
    _ => fail("expected U64Bound alias")
  }
  // Mixed enum falls back to Json instead of dropping booleans
  match model.def("MixedEnum") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="Json")
    _ => fail("expected MixedEnum Json alias")
  }
  // Typeless integer enum lowers to Int32 instead of failing StringEnum
  match model.def("IntEnum") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="Int32")
    _ => fail("expected IntEnum Int alias")
  }
  // Array without items lowers to [Json]
  match model.def("UntypedArray") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="[Json]")
    _ => fail("expected UntypedArray [Json] alias")
  }
  // Reserved keyword `recur` escaped to `recur_`
  match model.def("Discount") {
    Some(@ir.Record(r)) => inspect(r.fields[0].name, content="recur_")
    _ => fail("expected Discount record")
  }
  // HTTP 204 lowers to Empty even when spec attaches application/json {}
  let ops = model.operations()
  inspect(ops[0].responses[0].body_kind is @ir.Empty, content="true")
}

///|
test "alias_in_progress allows recursive structs via alias and rejects cyclic aliases" {
  let rec_yaml =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Rec
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Node:
    #|      type: object
    #|      properties:
    #|        next:
    #|          $ref: "#/components/schemas/NodeRef"
    #|    NodeRef:
    #|      $ref: "#/components/schemas/Node"
  let rec_ir = @ir.build_ir(@spec.load_yaml(rec_yaml))
  assert_eq(rec_ir.diags().has_errors(), false)
  match rec_ir.def("NodeRef") {
    Some(@ir.Alias(a)) =>
      inspect(@ir.field_type_to_text(a.target), content="Node")
    _ => fail("expected NodeRef alias to Node")
  }

  let cyc_yaml =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Cyc
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    A:
    #|      allOf:
    #|        - $ref: "#/components/schemas/B"
    #|    B:
    #|      allOf:
    #|        - $ref: "#/components/schemas/A"
  let cyc_ir = @ir.build_ir(@spec.load_yaml(cyc_yaml, mode=@spec.Lenient))
  assert_true(cyc_ir.diags().has_errors())
}
