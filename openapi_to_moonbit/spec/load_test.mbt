// Document-layer blackbox tests over inline fixtures (all backends — pure).
// The real-Golem-spec integration test lives in `spectest/` (native, file IO).

///|
const MINIMAL : String =
  #|openapi: "3.0.0"
  #|info:
  #|  title: Minimal
  #|  version: "1"
  #|paths:
  #|  /ping:
  #|    get:
  #|      operationId: ping
  #|      responses:
  #|        "200":
  #|          description: OK

///|
test "minimal doc loads with zero diagnostics" {
  let loaded = @spec.load_yaml(MINIMAL)
  inspect(loaded.diags.length(), content="0")
  inspect(loaded.doc.openapi, content="3.0.0")
  inspect(loaded.doc.info.title, content="Minimal")
  inspect(loaded.doc.paths.length(), content="1")
}

///|
test "operation decode: tags, parameters, security, responses" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths:
    #|  /agents/{id}:
    #|    get:
    #|      operationId: get_agent
    #|      summary: Get an agent
    #|      tags:
    #|        - Worker
    #|      deprecated: false
    #|      parameters:
    #|        - name: id
    #|          in: path
    #|          required: true
    #|          schema:
    #|            type: string
    #|            format: uuid
    #|        - name: cursor
    #|          in: query
    #|          style: form
    #|          explode: true
    #|          schema:
    #|            type: integer
    #|            format: int32
    #|      security:
    #|        - Cookie: []
    #|        - Token: []
    #|      responses:
    #|        "200":
    #|          description: OK
    #|        "404":
    #|          description: Missing
    #|
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.length(), content="0")
  let (_, item) = loaded.doc.paths[0]
  inspect(item.operations.length(), content="1")
  let (_, op) = item.operations[0]
  inspect(op.operation_id, content="get_agent")
  debug_inspect(op.tags, content="[\"Worker\"]")
  inspect(op.parameters.length(), content="2")
  match op.parameters[0] {
    @spec.Item(parameter) => {
      inspect(parameter.name, content="id")
      inspect(parameter.location is @spec.Path, content="true")
      inspect(parameter.required, content="true")
    }
    @spec.Ref(_) => fail("expected an inline parameter")
  }
  match op.parameters[1] {
    @spec.Item(parameter) => {
      inspect(parameter.required, content="false")
      let (style, explode) = parameter.style
      inspect(style is @spec.Form, content="true")
      inspect(explode, content="true")
    }
    @spec.Ref(_) => fail("expected an inline parameter")
  }
  inspect(op.responses.entries.length(), content="2")
}

///|
test "schema stays open: unknown keywords preserved in extras" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Foo:
    #|      type: string
    #|      format: hash
    #|      minLength: 3
    #|      pattern: "^[a-z]+$"
    #|      x-vendor: true
    #|      title: Foo title
    #|      nullable: true
    #|
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.length(), content="0")
  let components = match loaded.doc.components {
    Some(components) => components
    None => fail("expected components")
  }
  inspect(components.schemas.length(), content="1")
  let (_, schema_ref) = components.schemas[0]
  match schema_ref {
    @spec.Item(schema) => {
      debug_inspect(schema.type_, content="Some(\"string\")")
      debug_inspect(schema.format, content="Some(\"hash\")")
      inspect(schema.nullable, content="true")
      debug_inspect(schema.constraints.min_length, content="Some(3)")
      debug_inspect(schema.constraints.pattern, content="Some(\"^[a-z]+$\")")
      inspect(schema.extras.length(), content="1")
      inspect(schema.extras[0].0, content="x-vendor")
      debug_inspect(schema.extras[0].1.as_bool(), content="Some(true)")
    }
    @spec.Ref(_) => fail("expected an inline schema")
  }
}

///|
test "int32, int64 (including MIN), uint64, and JSON preserve_number_repr" {
  let (node, _) = @spec.parse_yaml_source(
    "big: 9999999999\nsmall: 12\nmin64: -9223372036854775808\nmaxu64: 18446744073709551615\nhuge: 99999999999999999999",
  )
  let obj = node.as_object().unwrap()
  debug_inspect(obj.get("big").unwrap().as_int64(), content="Some(9999999999)")
  debug_inspect(obj.get("big").unwrap().as_int32(), content="None")
  debug_inspect(obj.get("small").unwrap().as_int32(), content="Some(12)")
  debug_inspect(
    obj.get("min64").unwrap().as_int64(),
    content="Some(-9223372036854775808)",
  )
  debug_inspect(
    obj.get("maxu64").unwrap().as_uint64(),
    content="Some(18446744073709551615)",
  )
  debug_inspect(obj.get("maxu64").unwrap().as_int64(), content="None")
  debug_inspect(obj.get("huge").unwrap().as_uint64(), content="None")
  // JSON preserves exact literal text via preserve_number_repr=true
  let (jnode, _) = @spec.parse_json_source(
    "{\"f\": 12.0, \"u64\": 18446744073709551615}",
  )
  let jobj = jnode.as_object().unwrap()
  debug_inspect(
    jobj.get("f").unwrap().as_number_text(),
    content="Some(\"12.0\")",
  )
  debug_inspect(
    jobj.get("u64").unwrap().as_number_text(),
    content="Some(\"18446744073709551615\")",
  )
  inspect(
    jobj.get("u64").unwrap().to_json().stringify(),
    content="18446744073709551615",
  )
}

///|
test "duplicate keys flagged in both YAML and JSON; numeric YAML keys warn" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|info:
    #|  title: T2
    #|  version: "2"
    #|paths: {}
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.has_errors(), content="true")
  inspect(
    loaded.diags.messages().join("\n").contains("[E-duplicate-key] /info"),
    content="true",
  )
  // Last value still wins in the decoded model
  inspect(loaded.doc.info.title, content="T2")
  // Unquoted numeric YAML key is a warning, NOT E-duplicate-key
  let num_key_yaml =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths:
    #|  /p:
    #|    get:
    #|      operationId: p
    #|      responses:
    #|        200:
    #|          description: OK
  let num_loaded = @spec.load_yaml(num_key_yaml)
  inspect(num_loaded.diags.has_errors(), content="false")
  inspect(
    num_loaded.diags.messages().join("\n").contains("W-numeric-key"),
    content="true",
  )
  // JSON rejects duplicate keys hard
  let json_result = Ok(@spec.load_json("{\"a\": 1, \"a\": 2}")) catch {
    @spec.SpecError(message) => Err(message)
  }
  inspect(json_result is Err(_), content="true")
}

///|
test "multi-document YAML is a located error" {
  let result = Ok(@spec.load_yaml("a: 1\n---\nb: 2")) catch {
    @spec.SpecError(message) => Err(message)
  }
  inspect(result is Err(_), content="true")
}

///|
test "resolver handles #, #/, percent-encoding, ~0/~1, arrays, siblings, cycles, and caching" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Good:
    #|      type: string
    #|    "Has Space/Tilde~Name":
    #|      type: integer
    #|    SiblingAlias:
    #|      $ref: "#/components/schemas/Good"
    #|      description: ignored sibling
    #|    Dangling:
    #|      $ref: "#/components/schemas/Missing"
    #|    External:
    #|      $ref: "https://example.com/other.yaml#/Foo"
    #|    CycleA:
    #|      $ref: "#/components/schemas/CycleB"
    #|    CycleB:
    #|      $ref: "#/components/schemas/CycleA"
    #|    Arr:
    #|      type: array
    #|      enum: ["a", "b"]
    #|
  let loaded = @spec.load_yaml(text)
  let resolver = loaded.resolver
  // Root `#` resolves to document root
  inspect(resolver.resolve("#") is Some(_), content="true")
  // Percent-decoded + RFC 6901 escaped key
  inspect(
    resolver.resolve("#/components/schemas/Has%20Space~1Tilde~0Name") is Some(_),
    content="true",
  )
  // Array index resolution (valid vs leading zero)
  inspect(
    resolver.resolve("#/components/schemas/Arr/enum/0") is Some(_),
    content="true",
  )
  inspect(
    resolver.resolve("#/components/schemas/Arr/enum/01") is None,
    content="true",
  )
  // Ref chain chases through $ref even when sibling keys are present
  let resolved_sibling = resolver.resolve_ref_chain(
    "#/components/schemas/SiblingAlias",
  )
  debug_inspect(
    resolved_sibling.unwrap().as_object().unwrap().get("type"),
    content="Some(Str(\"string\"))",
  )
  // Dangling ref cached: second call does NOT emit duplicate diagnostic
  let before_dangling = loaded.diags.length()
  inspect(
    resolver.resolve_ref_chain("#/components/schemas/Dangling") is None,
    content="true",
  )
  let after_first = loaded.diags.length()
  inspect(
    resolver.resolve_ref_chain("#/components/schemas/Dangling") is None,
    content="true",
  )
  inspect(loaded.diags.length() == after_first, content="true")
  inspect(after_first > before_dangling, content="true")
  // External ref rejected
  inspect(
    resolver.resolve("https://example.com/other.yaml#/Foo") is None,
    content="true",
  )
  // Cycle detected immediately via visited set
  inspect(
    resolver.resolve_ref_chain("#/components/schemas/CycleA") is None,
    content="true",
  )
  let messages = loaded.diags.messages().join("\n")
  inspect(messages.contains("E-dangling-ref"), content="true")
  inspect(
    messages.contains("external references are not supported"),
    content="true",
  )
  inspect(messages.contains("circular $ref chain"), content="true")
}

///|
test "JSON source loads through the same tree" {
  let loaded = @spec.load_json(
    (
      #|{"openapi": "3.0.0", "info": {"title": "J", "version": "1"}, "paths": {}}
    ),
  )
  inspect(loaded.diags.length(), content="0")
  inspect(loaded.doc.info.title, content="J")
}

///|
test "explode without style and OAS default_explode per style" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths:
    #|  /q:
    #|    get:
    #|      operationId: q
    #|      parameters:
    #|        - name: a
    #|          in: query
    #|          explode: false
    #|          schema:
    #|            type: array
    #|        - name: b
    #|          in: query
    #|          style: spaceDelimited
    #|          schema:
    #|            type: array
    #|        - name: c
    #|          in: query
    #|          style: pipeDelimited
    #|          schema:
    #|            type: array
    #|        - name: d
    #|          in: query
    #|          schema:
    #|            type: array
    #|      responses:
    #|        "200":
    #|          description: OK
    #|          headers:
    #|            X-Custom:
    #|              style: simple
    #|              explode: true
    #|              schema:
    #|                type: string
    #|
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.length(), content="0")
  let (_, op) = loaded.doc.paths[0].1.operations[0]
  // a: omitted style -> Form, explicit explode: false MUST be respected
  match op.parameters[0] {
    @spec.Item(p) => {
      inspect(p.style.0 is @spec.Form, content="true")
      inspect(p.style.1, content="false")
    }
    _ => fail("expected inline param")
  }
  // b: spaceDelimited defaults to explode=false per OAS 3.0.3
  match op.parameters[1] {
    @spec.Item(p) => {
      inspect(p.style.0 is @spec.SpaceDelimited, content="true")
      inspect(p.style.1, content="false")
    }
    _ => fail("expected inline param")
  }
  // c: pipeDelimited defaults to explode=false per OAS 3.0.3
  match op.parameters[2] {
    @spec.Item(p) => {
      inspect(p.style.0 is @spec.PipeDelimited, content="true")
      inspect(p.style.1, content="false")
    }
    _ => fail("expected inline param")
  }
  // d: form defaults to explode=true
  match op.parameters[3] {
    @spec.Item(p) => {
      inspect(p.style.0 is @spec.Form, content="true")
      inspect(p.style.1, content="true")
    }
    _ => fail("expected inline param")
  }
  // Response header preserves style + explode
  match op.responses.entries[0].1 {
    @spec.Item(resp) =>
      match resp.headers[0].1 {
        @spec.Item(hdr) => {
          inspect(hdr.style.0 is @spec.Simple, content="true")
          inspect(hdr.style.1, content="true")
        }
        _ => fail("expected inline header")
      }
    _ => fail("expected inline response")
  }
}

///|
test "security preserves OR-of-AND semantics and empty optional {} entry" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths: {}
    #|security:
    #|  - {}
    #|  - A: []
    #|    B: ["read"]
    #|  - C: []
    #|
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.length(), content="0")
  inspect(loaded.doc.security.length(), content="3")
  // Entry 0: {} (optional auth)
  inspect(loaded.doc.security[0].schemes.length(), content="0")
  // Entry 1: A AND B
  inspect(loaded.doc.security[1].schemes.length(), content="2")
  inspect(loaded.doc.security[1].schemes[0].scheme, content="A")
  inspect(loaded.doc.security[1].schemes[1].scheme, content="B")
  debug_inspect(loaded.doc.security[1].schemes[1].scopes, content="[\"read\"]")
  // Entry 2: C
  inspect(loaded.doc.security[2].schemes.length(), content="1")
}

///|
test "StatusCode::of_key rejects 000..099 and canonicalizes wildcards" {
  debug_inspect(@spec.StatusCode::of_key("000"), content="None")
  debug_inspect(@spec.StatusCode::of_key("099"), content="None")
  debug_inspect(@spec.StatusCode::of_key("200"), content="Some(Code(200))")
  debug_inspect(
    @spec.StatusCode::of_key("4xx"),
    content="Some(Wildcard(\"4XX\"))",
  )
  debug_inspect(@spec.StatusCode::of_key("default"), content="Some(Default)")
}

///|
test "x-* extensions allowed in paths and responses" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths:
    #|  x-paths-meta: 1
    #|  /p:
    #|    get:
    #|      operationId: p
    #|      responses:
    #|        x-resp-meta: true
    #|        "200":
    #|          description: OK
    #|
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.length(), content="0")
  inspect(loaded.doc.extras.length(), content="1")
  inspect(
    loaded.doc.paths[0].1.operations[0].1.responses.extras.length(),
    content="1",
  )
}

///|
test "hostile documents emit exact located diagnostics without silent drops" {
  fn error_messages(text : String) -> String raise {
    let loaded = @spec.load_yaml(text)
    loaded.diags.messages().join("\n")
  }

  // W-version interpolates actual version string
  let v2 = error_messages(
    (
      #|openapi: "2.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|
    ),
  )
  inspect(
    v2.contains("only OpenAPI 3.x documents are supported, got \"2.0\""),
    content="true",
  )

  // missing parameter name emits E-missing instead of silent drop
  let missing_param_name = error_messages(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths:
      #|  /x:
      #|    get:
      #|      operationId: x
      #|      parameters:
      #|        - in: query
      #|          schema:
      #|            type: string
      #|      responses:
      #|        "200":
      #|          description: OK
      #|
    ),
  )
  inspect(
    missing_param_name.contains("parameter requires \"name\""),
    content="true",
  )

  // path parameter with required: false emits E-value
  let path_not_req = error_messages(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths:
      #|  /x/{id}:
      #|    get:
      #|      operationId: x
      #|      parameters:
      #|        - name: id
      #|          in: path
      #|          required: false
      #|          schema:
      #|            type: string
      #|      responses:
      #|        "200":
      #|          description: OK
      #|
    ),
  )
  inspect(path_not_req.contains("must have required: true"), content="true")

  // discriminator missing propertyName emits E-missing
  let bad_disc = error_messages(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  schemas:
      #|    U:
      #|      type: object
      #|      discriminator:
      #|        mapping: {}
      #|
    ),
  )
  inspect(
    bad_disc.contains("discriminator requires \"propertyName\""),
    content="true",
  )

  // apiKey with invalid `in: path` and missing name emits errors
  let bad_apikey = error_messages(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  securitySchemes:
      #|    Bad:
      #|      type: apiKey
      #|      in: path
      #|
    ),
  )
  inspect(
    bad_apikey.contains("must be query, header, or cookie; got \"path\""),
    content="true",
  )
  inspect(
    bad_apikey.contains("apiKey security scheme requires \"name\""),
    content="true",
  )

  // unmodeled security scheme type preserved via Other + extras
  let weird = @spec.load_yaml(
    (
      #|openapi: "3.0.0"
      #|info:
      #|  title: T
      #|  version: "1"
      #|paths: {}
      #|components:
      #|  securitySchemes:
      #|    Weird:
      #|      type: mutualTLS
      #|      x-extra: 1
      #|
    ),
    mode=@spec.Lenient,
  )
  inspect(weird.diags.has_errors(), content="false")
  inspect(weird.diags.length(), content="1")
  let comps = weird.doc.components.unwrap()
  inspect(comps.security_schemes.length(), content="1")
  match comps.security_schemes[0].1 {
    @spec.Item(s) => {
      debug_inspect(s.type_, content="Other(\"mutualTLS\")")
      inspect(s.extras.length(), content="1")
    }
    _ => fail("expected inline scheme")
  }
}

///|
test "malformed security scope skips the entry, not a false requirement" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths: {}
    #|security:
    #|  - Cookie: not-an-array
    #|
  let loaded = @spec.load_yaml(text)
  inspect(loaded.diags.has_errors(), content="true")
  inspect(loaded.doc.security.length(), content="0")
}

///|
test "string enum schema values are preserved as Node::Str" {
  let text =
    #|openapi: "3.0.0"
    #|info:
    #|  title: T
    #|  version: "1"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Status:
    #|      type: string
    #|      enum:
    #|        - Running
    #|        - Failed
    #|
  let loaded = @spec.load_yaml(text)
  let components = loaded.doc.components.unwrap()
  match components.schemas[0].1 {
    @spec.Item(schema) =>
      match schema.enum_ {
        Some(values) => inspect(values.length(), content="2")
        None => fail("expected enum values")
      }
    @spec.Ref(_) => fail("expected inline enum")
  }
}
