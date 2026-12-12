// Cross-target unit and determinism snapshot tests for `openapi_to_moonbit/gen`.

///|
let sample_spec : String =
  #|openapi: "3.0.3"
  #|info:
  #|  title: Petstore Demo
  #|  version: "1.0.0"
  #|  description: Sample API exercising all Phase 5 generator constructs.
  #|servers:
  #|  - url: https://api.petstore.example
  #|security:
  #|  - BearerAuth: []
  #|components:
  #|  securitySchemes:
  #|    BearerAuth:
  #|      type: http
  #|      scheme: bearer
  #|  schemas:
  #|    Status:
  #|      type: string
  #|      enum: [available, pending, sold]
  #|    PetId:
  #|      type: string
  #|      format: uuid
  #|    EventTime:
  #|      type: string
  #|      format: date-time
  #|    Pet:
  #|      type: object
  #|      description: A pet in the store.
  #|      required: [id, name, status, count, createdAt]
  #|      properties:
  #|        id:
  #|          $ref: "#/components/schemas/PetId"
  #|        name:
  #|          type: string
  #|        status:
  #|          $ref: "#/components/schemas/Status"
  #|        count:
  #|          type: integer
  #|          format: uint64
  #|        createdAt:
  #|          $ref: "#/components/schemas/EventTime"
  #|        nickname:
  #|          type: string
  #|          nullable: true
  #|        tags:
  #|          type: array
  #|          items:
  #|            type: string
  #|        meta:
  #|          type: object
  #|          additionalProperties:
  #|            type: string
  #|    Action:
  #|      oneOf:
  #|        - type: object
  #|          required: [kind]
  #|          properties:
  #|            kind:
  #|              type: string
  #|              enum: [ping]
  #|        - type: object
  #|          required: [kind, target]
  #|          properties:
  #|            kind:
  #|              type: string
  #|              enum: [feed]
  #|            target:
  #|              type: string
  #|paths:
  #|  /pets/{petId}:
  #|    get:
  #|      operationId: getPet
  #|      tags: [Pets]
  #|      parameters:
  #|        - name: petId
  #|          in: path
  #|          required: true
  #|          schema:
  #|            $ref: "#/components/schemas/PetId"
  #|        - name: verbose
  #|          in: query
  #|          required: false
  #|          schema:
  #|            type: boolean
  #|      responses:
  #|        "200":
  #|          description: Found pet
  #|          headers:
  #|            X-Request-Id:
  #|              required: true
  #|              schema:
  #|                type: string
  #|          content:
  #|            application/json:
  #|              schema:
  #|                $ref: "#/components/schemas/Pet"
  #|  /pets:
  #|    post:
  #|      operationId: createPet
  #|      tags: [Pets]
  #|      requestBody:
  #|        required: true
  #|        content:
  #|          application/json:
  #|            schema:
  #|              $ref: "#/components/schemas/Pet"
  #|      responses:
  #|        "200":
  #|          description: Existing pet
  #|          content:
  #|            application/json:
  #|              schema:
  #|                $ref: "#/components/schemas/Pet"
  #|        "201":
  #|          description: Created pet
  #|          content:
  #|            application/json:
  #|              schema:
  #|                $ref: "#/components/schemas/Pet"
  #|  /pets/{petId}/upload:
  #|    post:
  #|      operationId: uploadPetPhoto
  #|      tags: [Pets]
  #|      parameters:
  #|        - name: petId
  #|          in: path
  #|          required: true
  #|          schema:
  #|            type: string
  #|      requestBody:
  #|        required: true
  #|        content:
  #|          multipart/form-data:
  #|            schema:
  #|              type: object
  #|              required: [file, caption]
  #|              properties:
  #|                file:
  #|                  type: string
  #|                  format: binary
  #|                caption:
  #|                  type: string
  #|      responses:
  #|        "204":
  #|          description: Uploaded
  #|  /pets/{petId}/stream:
  #|    get:
  #|      operationId: streamPetEvents
  #|      tags: [Pets]
  #|      parameters:
  #|        - name: petId
  #|          in: path
  #|          required: true
  #|          schema:
  #|            type: string
  #|      responses:
  #|        "101":
  #|          description: WebSocket upgrade
  #|  /internal/skip:
  #|    get:
  #|      operationId: internalDebug
  #|      tags: [Internal]
  #|      responses:
  #|        "200":
  #|          description: Debug

///|
fn find_file(proj : @gen.GeneratedProject, path : String) -> String {
  for f in proj.files {
    if f.path == path {
      return f.content
    }
  }
  ""
}

///|
test "generate is byte-deterministic and produces expected project layout, derives, and codecs" {
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="vigoo/petstore_client"),
    open_string_enums: true,
    ignored_paths: ["/internal/*"],
  }
  let loaded = @spec.load_yaml(sample_spec)
  assert_eq(loaded.diags.has_errors(), false)
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options())
  assert_eq(ir.diags().has_errors(), false)

  let p1 = @gen.generate(sample_spec, ir, cfg) catch {
    @doc.CodegenError(msg) => fail("generate failed: " + msg)
  }
  let p2 = @gen.generate(sample_spec, ir, cfg)
  assert_eq(p1, p2)
  assert_eq(p1.spec_hash.length(), 64)

  // Ignored path /internal/skip must not generate ops_internal.mbt
  assert_eq(find_file(p1, "ops_internal.mbt"), "")
  assert_true(find_file(p1, "ops_pets.mbt") != "")
  assert_true(
    find_file(p1, ".openapi-moonbit-manifest").contains("model/types.mbt"),
  )

  // Verify fixed-point derives: Pet contains `@rjson.DateTime` which supports Eq & Compare!
  let models = find_file(p1, "model/types.mbt")
  assert_true(models.contains("pub(all) struct Pet"))
  assert_true(models.contains("read_uint64()"))
  assert_true(models.contains("write_uint64("))
  assert_true(models.contains("read_datetime()"))
  assert_true(models.contains("@rjson.DateTime"))
  assert_true(models.contains("Unknown(String)"))
  assert_true(models.contains("#derive(Debug, Eq, Compare)"))
  // Verify ergonomic `Pet::new` constructor is emitted (Pet has optional fields)
  assert_true(models.contains("pub fn Pet::new("))
  // Verify fluent Client mutators & private operation helpers
  let client_src = find_file(p1, "client.mbt")
  assert_true(client_src.contains("Client::with_auth("))
  assert_true(client_src.contains("Client::with_base_url("))
  assert_true(client_src.contains("Client::expand_op_path("))
  assert_true(client_src.contains("Client::send_request("))

  // Verify generated error.mbt implements Show and exposes to_string (including WebSocket arm)
  let err_src = find_file(p1, "error.mbt")
  assert_true(err_src.contains("pub impl Show for ApiError with fn output"))
  assert_true(err_src.contains("pub extend ApiError with Show::{ to_string }"))
  assert_true(err_src.contains("WebSocket(err) => logger.write_object(err)"))

  // Verify operations: header-wrapped GetPetResponse, multi-status CreatePetResult,
  // multipart upload, and 101 WebSocket dialer routing
  let ops = find_file(p1, "ops_pets.mbt")
  assert_true(ops.contains("pub(all) struct GetPetResponse"))
  assert_true(ops.contains("pub(all) enum CreatePetResult"))
  assert_true(ops.contains("MultipartBuilder::new()"))
  assert_true(ops.contains("__dialer.dial("))

  // Verify inspect_report output
  let report = @gen.inspect_report(ir, cfg)
  assert_true(report.contains("Petstore Demo"))
  assert_true(report.contains("websocket 101:  1"))
  assert_true(report.contains("header-wrapped: 1"))
  assert_true(report.contains("multi-success:  1"))
}

///|
test "tri-state, format_overrides, renames, split threshold, closed enums, Encoding A, untagged, empty record" {
  let rich_spec =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Rich API
    #|  version: "2.0.0"
    #|components:
    #|  schemas:
    #|    EmptyObj:
    #|      type: object
    #|    Cat:
    #|      type: object
    #|      required: [kind, lives]
    #|      properties:
    #|        kind:
    #|          type: string
    #|          enum: [cat]
    #|        lives:
    #|          type: integer
    #|    Dog:
    #|      type: object
    #|      required: [kind, bark]
    #|      properties:
    #|        kind:
    #|          type: string
    #|          enum: [dog]
    #|        bark:
    #|          type: boolean
    #|    Animal:
    #|      oneOf:
    #|        - $ref: "#/components/schemas/Cat"
    #|        - $ref: "#/components/schemas/Dog"
    #|      discriminator:
    #|        propertyName: kind
    #|        mapping:
    #|          cat: "#/components/schemas/Cat"
    #|          dog: "#/components/schemas/Dog"
    #|    FlexValue:
    #|      oneOf:
    #|        - type: string
    #|        - type: integer
    #|    PatchBody:
    #|      type: object
    #|      properties:
    #|        note:
    #|          type: string
    #|          nullable: true
    #|        ts:
    #|          type: string
    #|          format: date-time
    #|    Color:
    #|      type: string
    #|      enum: [red, blue]
    #|paths:
    #|  /items:
    #|    patch:
    #|      operationId: patchItem
    #|      tags: [Items]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: "#/components/schemas/PatchBody"
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/Animal"
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="acme/rich_client"),
    open_string_enums: false,
    open_tagged_unions: true,
    tri_state: true,
    format_overrides: Map([("date-time", "String")]),
    type_renames: Map([("Color", "PaletteColor")]),
    operation_renames: Map([("patchItem", "update_item")]),
    license_header: ["Copyright Acme Corp."],
    model_split_threshold: 2,
  }
  let loaded = @spec.load_yaml(rich_spec)
  assert_eq(loaded.diags.has_errors(), false)
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options())
  assert_eq(ir.diags().has_errors(), false)

  let proj = @gen.generate(rich_spec, ir, cfg)
  // Tri-state file emitted
  let ts = find_file(proj, "model/tri_state.mbt")
  assert_true(ts.contains("pub(all) enum NullableField[T]"))
  assert_true(ts.contains("// Copyright Acme Corp."))
  // Split semantically by group (model_split_threshold=2, 7 schemas):
  // Items-exclusive schemas live in model/items.mbt; unreferenced schemas in model/shared.mbt
  assert_eq(find_file(proj, "model/types.mbt"), "")
  let shared = find_file(proj, "model/shared.mbt")
  let items_m = find_file(proj, "model/items.mbt")
  assert_true(shared.contains("pub type EmptyObj = @cjson.Json"))
  assert_true(items_m.contains("pub(all) enum Animal"))
  assert_true(items_m.contains("Unknown(@cjson.Json)"))
  assert_true(shared.contains("pub(all) enum FlexValue"))
  assert_true(shared.contains("pub(all) enum PaletteColor"))
  assert_eq(shared.contains("Unknown(String)"), false)
  assert_true(items_m.contains("NullableField[String]"))
  // date-time overridden to String -> no moonbitlang/x/time import!
  assert_eq(
    find_file(proj, "model/moon.pkg").contains("moonbitlang/x/time"),
    false,
  )
  // Per-group trait + impl + extend with operation rename applied
  let ops = find_file(proj, "ops_items.mbt")
  assert_true(ops.contains("pub(open) trait ItemsClient"))
  assert_true(ops.contains("with fn update_item"))
  assert_true(ops.contains("pub extend Client with ItemsClient"))
  // Spec has no security section -> auth still applied by default (C8)
  assert_eq(ops.contains("apply_auth=false"), false)
  // Non-WS client error.mbt implements Show without a WebSocket arm
  let rich_err = find_file(proj, "error.mbt")
  assert_true(rich_err.contains("pub impl Show for ApiError with fn output"))
  assert_true(rich_err.contains("pub extend ApiError with Show::{ to_string }"))
  assert_eq(rich_err.contains("WebSocket("), false)
  // Custom error_name propagates consistently into Show impl and extend
  let custom_err_cfg : @config.GeneratorConfig = {
    ..cfg,
    error_name: "RichClientError",
  }
  let custom_proj = @gen.generate(rich_spec, ir, custom_err_cfg)
  let custom_err = find_file(custom_proj, "error.mbt")
  assert_true(
    custom_err.contains("pub impl Show for RichClientError with fn output"),
  )
  assert_true(
    custom_err.contains("pub extend RichClientError with Show::{ to_string }"),
  )
  assert_true(custom_err.contains("Transport(err) => logger.write_object(err)"))
}

///|
test "adversarial regressions: hex escapes, built-in method collision, rename collision, nested Json alias, headers, wildcards" {
  // C3: alias-only spec with nested JsonValue imports cjson
  let alias_only =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Alias Only
    #|  version: "1.0.0"
    #|components:
    #|  schemas:
    #|    AnyList:
    #|      type: array
    #|      items: {}
    #|paths: {}
  let a_ir = @ir.build_ir(@spec.load_yaml(alias_only))
  let a_proj = @gen.generate(
    alias_only,
    a_ir,
    @config.GeneratorConfig::default(),
  )
  assert_true(
    find_file(a_proj, "model/moon.pkg").contains("moonbitlang/core/json"),
  )

  // C5 + H1 + L2 + C1 + M4 + H6 + C4: op named `config` avoids colliding with Client::config,
  // 2XX before 200 puts 200 first, Status2Xx naming, Char/Bool headers, control-char hex escape
  let adv_spec =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Adversarial
    #|  version: "1.0.0"
    #|components:
    #|  schemas:
    #|    Alpha:
    #|      type: object
    #|      required: [val]
    #|      properties:
    #|        val:
    #|          type: string
    #|    Beta:
    #|      type: object
    #|      required: [val]
    #|      properties:
    #|        val:
    #|          type: string
    #|paths:
    #|  /config:
    #|    get:
    #|      operationId: config
    #|      tags: [Core]
    #|      responses:
    #|        "2XX":
    #|          description: wildcard
    #|        "200":
    #|          description: exact
    #|          headers:
    #|            X-Initial:
    #|              required: true
    #|              schema:
    #|                type: string
    #|                format: char
    #|            X-Flag:
    #|              required: true
    #|              schema:
    #|                type: boolean
    #|          content:
    #|            application/json:
    #|              schema:
    #|                type: string
    #|  /ws:
    #|    get:
    #|      operationId: wsConnect
    #|      tags: [Core]
    #|      responses:
    #|        "101":
    #|          description: ws
  let adv_ir = @ir.build_ir(@spec.load_yaml(adv_spec))
  let adv_proj = @gen.generate(
    adv_spec,
    adv_ir,
    @config.GeneratorConfig::default(),
  )
  let adv_ops = find_file(adv_proj, "ops_core.mbt")
  // C5: built-in Client::config reserved -> operation gets config2
  assert_true(adv_ops.contains("pub(open) trait CoreClient"))
  assert_true(adv_ops.contains("with fn config2"))
  // H1 + L2: exact 200 appears before 200..<300, variant is Status2Xx (not StatusV2Xx)
  assert_true(adv_ops.contains("Status2Xx"))
  assert_eq(adv_ops.contains("StatusV2Xx"), false)
  let idx_200 = adv_ops.find("200 =>").unwrap()
  let idx_wild = adv_ops.find("200..<300 =>").unwrap()
  assert_true(idx_200 < idx_wild)
  // C1 + M4: Char header and strict Bool header parsing
  assert_true(adv_ops.contains("invalid char header"))
  assert_true(adv_ops.contains("invalid boolean header"))
  // H6: case-insensitive ws scheme conversion + H5 append_cookie helper
  let adv_client = find_file(adv_proj, "client.mbt")
  assert_true(adv_client.contains("url.to_lower()"))
  assert_true(adv_client.contains("fn append_cookie"))

  // C6: duplicate type_renames target raises CodegenError
  let dup_cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(),
    type_renames: Map([("Alpha", "Shared"), ("Beta", "Shared")]),
  }
  let dup_res = Ok(@gen.generate(adv_spec, adv_ir, dup_cfg)) catch {
    e => Err(e)
  }
  assert_true(dup_res is Err(_))
}

///|
test "optional non-string response headers treat empty and null as None" {
  let hdr_spec =
    #|openapi: "3.0.0"
    #|info:
    #|  title: Headers
    #|  version: "1.0.0"
    #|paths:
    #|  /check:
    #|    get:
    #|      operationId: checkHeaders
    #|      tags: [Core]
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          headers:
    #|            Access-Control-Allow-Credentials:
    #|              schema:
    #|                type: boolean
    #|            X-Note:
    #|              schema:
    #|                type: string
    #|          content:
    #|            application/json:
    #|              schema:
    #|                type: string
  let hdr_ir = @ir.build_ir(@spec.load_yaml(hdr_spec))
  let hdr_proj = @gen.generate(
    hdr_spec,
    hdr_ir,
    @config.GeneratorConfig::default(),
  )
  let ops = find_file(hdr_proj, "ops_core.mbt")
  // Optional boolean header guards against "" and "null"
  assert_true(ops.contains("__raw_hdr != \"\" && __raw_hdr != \"null\""))
  // Plain String optional header still accepts any raw header string
  assert_true(ops.contains("Some(__raw_hdr) => Some(__raw_hdr)"))
}

///|
test "streaming response errdefer only emitted when header parsing can raise" {
  let stream_spec =
    #|openapi: "3.0.0"
    #|info:
    #|  title: StreamHeaders
    #|  version: "1.0.0"
    #|paths:
    #|  /stream-infallible:
    #|    get:
    #|      operationId: streamInfallible
    #|      tags: [Infallible]
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          headers:
    #|            X-Song-Id:
    #|              schema:
    #|                type: string
    #|          content:
    #|            text/event-stream:
    #|              schema:
    #|                type: string
    #|  /stream-fallible:
    #|    get:
    #|      operationId: streamFallible
    #|      tags: [Fallible]
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          headers:
    #|            X-Count:
    #|              schema:
    #|                type: integer
    #|          content:
    #|            text/event-stream:
    #|              schema:
    #|                type: string
  let ir = @ir.build_ir(@spec.load_yaml(stream_spec))
  let proj = @gen.generate(stream_spec, ir, @config.GeneratorConfig::default())
  let inf_ops = find_file(proj, "ops_infallible.mbt")
  let fal_ops = find_file(proj, "ops_fallible.mbt")
  assert_eq(inf_ops.contains("errdefer __sresp.close()"), false)
  assert_true(fal_ops.contains("errdefer __sresp.close()"))
}

///|
test "multi-status streaming result enum omits #derive(Debug)" {
  let multi_stream_spec =
    #|openapi: "3.0.0"
    #|info:
    #|  title: MultiStream
    #|  version: "1.0.0"
    #|paths:
    #|  /watch:
    #|    get:
    #|      operationId: watchEvents
    #|      tags: [Watch]
    #|      responses:
    #|        "200":
    #|          description: stream
    #|          content:
    #|            text/event-stream:
    #|              schema:
    #|                type: string
    #|        "204":
    #|          description: empty
  let ir = @ir.build_ir(@spec.load_yaml(multi_stream_spec))
  let proj = @gen.generate(
    multi_stream_spec,
    ir,
    @config.GeneratorConfig::default(),
  )
  let ops = find_file(proj, "ops_watch.mbt")
  assert_true(ops.contains("pub(all) enum WatchEventsResult"))
  assert_eq(
    ops.contains("#derive(Debug)\npub(all) enum WatchEventsResult"),
    false,
  )
}

///|
test "generated code omits redundant type and package qualifiers (issue #3)" {
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="vigoo/w73_unit"),
    open_string_enums: true,
    tri_state: true,
    emit_validators: true,
    emit_typed_errors: true,
    emit_tests: true,
  }
  let loaded = @spec.load_yaml(sample_spec)
  assert_eq(loaded.diags.has_errors(), false)
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options())
  assert_eq(ir.diags().has_errors(), false)
  let proj = @gen.generate(sample_spec, ir, cfg)

  for f in proj.files {
    if !f.path.has_suffix(".mbt") {
      continue
    }
    assert_eq(f.content.contains("Option::"), false)
    assert_eq(f.content.contains("Auth::None"), false)
    assert_eq(f.content.contains("Auth::Bearer"), false)
    assert_eq(f.content.contains("Auth::Basic"), false)
    assert_eq(f.content.contains("Auth::ApiKey"), false)
    assert_eq(f.content.contains("Auth::Combined"), false)
    assert_eq(f.content.contains("NullableField::"), false)
    assert_eq(f.content.contains("@encoding.MissingPathParam"), false)
    assert_eq(f.content.contains("@encoding.InvalidValue"), false)
    assert_eq(f.content.contains("@encoding.PathStyle::"), false)
    assert_eq(f.content.contains("@encoding.QueryStyle::"), false)
    assert_eq(f.content.contains("@cjson.String("), false)
    assert_eq(f.content.contains("@cjson.Object("), false)
  }

  let cfg_src = find_file(proj, "config.mbt")
  assert_true(cfg_src.contains(": Auth = None"))
  assert_true(cfg_src.contains("Bearer(token)"))
  let client_src = find_file(proj, "client.mbt")
  assert_true(client_src.contains(": Auth = None"))
  assert_true(client_src.contains("Some(existing) if !existing.is_empty() =>"))
  assert_true(client_src.contains("ApiKeyQuery(name~, value~) =>"))
  assert_true(client_src.contains("MissingPathParam(n) =>"))
  assert_true(client_src.contains("InvalidValue(msg) =>"))
  assert_true(client_src.contains("Api(status=resp.status(), body~, parsed~)"))
  let ops_src = find_file(proj, "ops_pets.mbt")
  assert_true(ops_src.contains("Status200("))
  assert_eq(ops_src.contains("CreatePetResult::Status200("), false)
  assert_eq(ops_src.contains("GetPetResponse::{"), false)
  let models_src = find_file(proj, "model/types.mbt")
  assert_true(models_src.contains(": NullableField[String] = Absent"))
  assert_true(models_src.contains("None => Absent"))
  assert_true(models_src.contains("Value(__fr.read_string())"))
  let ops_test_src = find_file(proj, "gentests/operations_test.mbt")
  assert_true(ops_test_src.contains("auth=Bearer(\"test-token\")"))
}

///|
test "emit_tests enables wasm target in gentests and documents Testing in README (issue #4)" {
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="vigoo/issue4_async"),
    emit_tests: true,
  }
  let loaded = @spec.load_yaml(sample_spec)
  assert_eq(loaded.diags.has_errors(), false)
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options())
  assert_eq(ir.diags().has_errors(), false)
  let proj = @gen.generate(sample_spec, ir, cfg)

  let pkg_src = find_file(proj, "gentests/moon.pkg")
  assert_true(pkg_src.contains("supported_targets = \"native+js+wasm\""))
  assert_eq(pkg_src.contains("supported_targets = \"native+js\""), false)
  assert_true(pkg_src.contains("\"moonbitlang/core/async\""))
  assert_true(pkg_src.contains("\"allow-experimental-packages\""))

  let readme = find_file(proj, "README.mbt.md")
  assert_true(readme.contains("## Testing"))
  assert_true(readme.contains("moon test\n"))
  assert_true(readme.contains("moon test --target native"))
  assert_true(readme.contains("moon test --target js"))
  assert_true(readme.contains("moon test --target wasm"))
  assert_true(readme.contains("wasm-gc"))
}

///|
test "emit_tests sync-only gentests omits supported_targets and ignores alias strings in examples/headers (issue #4)" {
  let sync_only_spec =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Models Only API
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Note:
    #|      type: object
    #|      required: [text]
    #|      properties:
    #|        text:
    #|          type: string
    #|          example: "Contact @client.admin, @ws.ops, @uuid.gen for async test "
    #|      example:
    #|        text: "Contact @client.admin, @ws.ops, @uuid.gen for async test "
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="vigoo/issue4_sync"),
    license_header: ["See @ws.example.com and @uuid.example.com"],
    emit_tests: true,
  }
  let loaded = @spec.load_yaml(sync_only_spec)
  assert_eq(loaded.diags.has_errors(), false)
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options())
  assert_eq(ir.diags().has_errors(), false)
  let proj = @gen.generate(sync_only_spec, ir, cfg)

  let pkg_src = find_file(proj, "gentests/moon.pkg")
  assert_eq(pkg_src.contains("supported_targets"), false)
  assert_eq(pkg_src.contains("moonbitlang/core/async"), false)
  assert_eq(pkg_src.contains("allow-experimental-packages"), false)
  assert_eq(pkg_src.contains("\"vigoo/issue4_sync\""), false)
  assert_eq(pkg_src.contains("openapi_client_runtime/ws"), false)
  assert_eq(pkg_src.contains("moonbitlang/x/uuid"), false)

  let readme = find_file(proj, "README.mbt.md")
  assert_true(readme.contains("## Testing"))
  assert_true(readme.contains("moon test --target wasm-gc"))
  assert_eq(readme.contains("\n\n\n"), false)

  // Without emit_tests, README omits the Testing section
  let no_tests_cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="vigoo/issue4_notests"),
    emit_tests: false,
  }
  let no_tests_proj = @gen.generate(sync_only_spec, ir, no_tests_cfg)
  let no_tests_readme = find_file(no_tests_proj, "README.mbt.md")
  assert_eq(no_tests_readme.contains("## Testing"), false)
}
