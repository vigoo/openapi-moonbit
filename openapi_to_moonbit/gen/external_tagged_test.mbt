// Codegen tests for externally-tagged single-key oneOf enums (issue #1).

///|
test "codegen emits strongly-typed enums and FromJson/ToJson codecs for externally-tagged oneOf schemas" {
  let spec =
    #|openapi: "3.1.0"
    #|info:
    #|  title: Golem External Tagged
    #|  version: "1.6.0"
    #|components:
    #|  schemas:
    #|    GeoPoint:
    #|      type: object
    #|      required: [lat, lon]
    #|      properties:
    #|        lat: { type: number }
    #|        lon: { type: number }
    #|    Input_ApiError:
    #|      title: ApiError
    #|      example:
    #|        NotFound: "missing item"
    #|      oneOf:
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Forbidden]
    #|          properties:
    #|            Forbidden: { type: string }
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [NotFound]
    #|          properties:
    #|            NotFound: { type: string }
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Validation]
    #|          properties:
    #|            Validation: { type: string }
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Conflict]
    #|          properties:
    #|            Conflict: { type: string }
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Upstream]
    #|          properties:
    #|            Upstream: { type: string }
    #|    Input_StringPatch:
    #|      title: StringPatch
    #|      example: Keep
    #|      oneOf:
    #|        - const: Keep
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Set]
    #|          properties:
    #|            Set: { type: string }
    #|        - const: Clear
    #|    GeoPointPatch:
    #|      x-moonbit-open: true
    #|      oneOf:
    #|        - const: Keep
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Set]
    #|          properties:
    #|            Set:
    #|              $ref: "#/components/schemas/GeoPoint"
    #|        - const: Clear
    #|paths:
    #|  /patch:
    #|    post:
    #|      operationId: applyPatch
    #|      tags: [Patches]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: "#/components/schemas/Input_StringPatch"
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/GeoPointPatch"
    #|        "400":
    #|          description: err
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/Input_ApiError"
    #|
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(module_name="acme/golem_client"),
    emit_tests: true,
    emit_typed_errors: true,
  }
  let loaded = @spec.load_yaml(spec)
  assert_eq(loaded.diags.length(), 0)
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options())
  assert_eq(ir.diags().length(), 0)

  let proj = @gen.generate(spec, ir, cfg)
  let models = find_file(proj, "model/types.mbt")
  // Closed all-object enum gets Debug, Eq, Compare and single-key object codec
  assert_true(models.contains("pub(all) enum InputApiError"))
  assert_true(models.contains("Forbidden(String)"))
  assert_true(models.contains("Upstream(String)"))
  assert_true(models.contains("expected single-key object for InputApiError"))
  // Mixed unit + object enum gets Keep / Set(String) / Clear
  assert_true(models.contains("pub(all) enum InputStringPatch"))
  assert_true(models.contains("@cjson.String(__tag)"))
  assert_true(
    models.contains("InputStringPatch::Keep => @rjson.write_string(\"Keep\")"),
  )
  assert_true(models.contains("InputStringPatch::Set(__payload) =>"))
  assert_true(
    models.contains(".field(\"Set\", @rjson.write_string(__payload))"),
  )
  // Open externally-tagged enum gets Unknown(@cjson.Json) and omits Compare
  assert_true(models.contains("pub(all) enum GeoPointPatch"))
  assert_true(models.contains("Unknown(@cjson.Json)"))
  assert_true(models.contains("GeoPointPatch::Unknown(raw) => raw"))

  // Generated example tests include both InputApiError and InputStringPatch
  let ex_tests = find_file(proj, "gentests/examples_test.mbt")
  assert_true(ex_tests.contains("@model.InputApiError"))
  assert_true(ex_tests.contains("@model.InputStringPatch"))

  // Inspect report counts all 3 as tagged_unions
  let report = @gen.inspect_report(ir, cfg)
  assert_true(report.contains("tagged_unions:  3"))
  assert_true(report.contains("Diagnostics: 0 errors, 0 warnings"))
}
