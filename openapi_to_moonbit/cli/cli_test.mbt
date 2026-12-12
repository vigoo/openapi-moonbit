// Blackbox unit and end-to-end filesystem tests for `vigoo/openapi_to_moonbit/cli` (plan 5.8, 5.9).

///|
test "parse_args parses flags, overrides, and rejects missing required flags" {
  let parsed = @cli.parse_args([
    "generate", "--spec", "api.yaml", "--out=out_dir", "--module", "acme/sdk", "--version=1.2.3",
    "--open-enums", "--open-unions", "--tri-state", "--ignore-path", "/debug/*",
    "--format-override", "date-time=String", "--type-rename", "Foo=Bar", "--op-rename",
    "getPet=fetch_pet", "--model-split-threshold", "100", "--lenient",
  ])
  assert_eq(parsed.subcommand, @cli.Generate)
  assert_eq(parsed.spec_path, "api.yaml")
  assert_eq(parsed.out_dir, "out_dir")
  assert_eq(parsed.module_name, Some("acme/sdk"))
  assert_eq(parsed.module_version, Some("1.2.3"))
  assert_eq(parsed.open_string_enums, Some(true))
  assert_eq(parsed.open_tagged_unions, Some(true))
  assert_eq(parsed.tri_state, Some(true))
  assert_eq(parsed.ignored_paths, ["/debug/*"])
  assert_eq(parsed.format_overrides.get("date-time"), Some("String"))
  assert_eq(parsed.type_renames.get("Foo"), Some("Bar"))
  assert_eq(parsed.operation_renames.get("getPet"), Some("fetch_pet"))
  assert_eq(parsed.model_split_threshold, Some(100))
  assert_eq(parsed.lenient, true)

  let merged = @cli.apply_cli_overrides(
    @config.GeneratorConfig::default(),
    parsed,
  )
  assert_eq(merged.module_name, "acme/sdk")
  assert_eq(merged.open_string_enums, true)
  assert_eq(merged.tri_state, true)

  let missing_out = Ok(@cli.parse_args(["generate", "--spec", "a.yaml"])) catch {
    e => Err(e)
  }
  assert_true(missing_out is Err(_))

  let missing_spec = Ok(@cli.parse_args(["inspect"])) catch { e => Err(e) }
  assert_true(missing_spec is Err(_))

  // Short flags, negatable flags, help, version, and conflicting flags
  assert_eq(parsed.format, true)
  assert_eq(parsed.emit_tests, None)

  let short_parsed = @cli.parse_args([
    "generate", "-s", "api.yaml", "-o", "out", "--no-tri-state", "--closed-enums",
    "--no-format", "--emit-tests",
  ])
  assert_eq(short_parsed.spec_path, "api.yaml")
  assert_eq(short_parsed.out_dir, "out")
  assert_eq(short_parsed.tri_state, Some(false))
  assert_eq(short_parsed.open_string_enums, Some(false))
  assert_eq(short_parsed.format, false)
  assert_eq(short_parsed.emit_tests, Some(true))

  let no_tests_parsed = @cli.parse_args([
    "check", "-s", "api.yaml", "-o", "out", "--no-emit-tests", "--format",
  ])
  assert_eq(no_tests_parsed.format, true)
  assert_eq(no_tests_parsed.emit_tests, Some(false))

  let conflict = Ok(
    @cli.parse_args([
      "generate", "-s", "a.yaml", "-o", "out", "--open-enums", "--closed-enums",
    ]),
  ) catch {
    e => Err(e)
  }
  assert_true(conflict is Err(_))

  let ver = @cli.parse_args(["--version"])
  assert_eq(ver.subcommand, @cli.Version("0.1.0"))

  let help_sub = @cli.parse_args(["generate", "--help"])
  match help_sub.subcommand {
    @cli.Help(txt) => assert_true(txt.contains("--spec"))
    _ => fail("expected Help outcome for `generate --help`")
  }

  // Empty --module / --out / KEY=VALUE rejected
  let empty_out = Ok(@cli.parse_args(["generate", "-s", "a.yaml", "-o", "   "])) catch {
    e => Err(e)
  }
  assert_true(empty_out is Err(_))

  let empty_mod = Ok(
    @cli.parse_args(["generate", "-s", "a.yaml", "-o", "out", "--module", ""]),
  ) catch {
    e => Err(e)
  }
  assert_true(empty_mod is Err(_))

  // H8: join_path("/") avoids double slash
  assert_eq(@cli.join_path("/", "foo.mbt"), "/foo.mbt")
  assert_eq(@cli.join_path("/tmp/out/", "a/b.mbt"), "/tmp/out/a/b.mbt")
}

///|
async test "CLI generate, check (byte-stable + drift detection), and stale-file cleanup preserve unowned files" {
  let base = "/tmp/openapi_moonbit_cli_test_v2"
  let spec_path = base + "/spec.yaml"
  let out_dir = base + "/out"
  @cli.ensure_dir_recursive(base)
  // H7: reject unsafe path traversal in GeneratedProject
  let evil_proj : @gen.GeneratedProject = {
    files: [{ path: "../escape.mbt", content: "// evil", }],
    manifest: ["../escape.mbt"],
    spec_hash: "0",
  }
  let evil_write = Ok(@cli.write_generated_project(out_dir, evil_proj)) catch {
    e => Err(e)
  }
  assert_true(evil_write is Err(_))

  let spec_v1 =
    #|openapi: "3.0.3"
    #|info:
    #|  title: CLI Test API
    #|  version: "1.0.0"
    #|paths:
    #|  /alpha:
    #|    get:
    #|      operationId: getAlpha
    #|      tags: [Alpha]
    #|      responses:
    #|        "200":
    #|          description: ok
    #|  /beta:
    #|    get:
    #|      operationId: getBeta
    #|      tags: [Beta]
    #|      responses:
    #|        "200":
    #|          description: ok
  @fs.write_string_to_file(spec_path, spec_v1)

  // 1. Inspect succeeds
  let (ic, ilines) = @cli.run_with_args(["inspect", "--spec", spec_path])
  assert_eq(ic, 0)
  assert_true(ilines.join("\n").contains("CLI Test API"))

  // 2. Generate v1
  let (gc, _) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_dir, "--module", "acme/cli_test",
  ])
  assert_eq(gc, 0)
  assert_true(@fs.path_exists(out_dir + "/ops_alpha.mbt"))
  assert_true(@fs.path_exists(out_dir + "/ops_beta.mbt"))

  // Create a hand-written unowned file under ext/
  @cli.ensure_dir_recursive(out_dir + "/ext")
  let hand_written = out_dir + "/ext/helper.mbt"
  @fs.write_string_to_file(hand_written, "// hand-written\n")

  // 3. Check passes byte-identically
  let (cc1, _) = @cli.run_with_args([
    "check", "--spec", spec_path, "--out", out_dir, "--module", "acme/cli_test",
  ])
  assert_eq(cc1, 0)

  // 4. Mutate a generated file -> check fails with exit code 1 and reports modified
  let alpha_path = out_dir + "/ops_alpha.mbt"
  @fs.write_string_to_file(alpha_path, "// drifted\n")
  let (cc2, diff_lines) = @cli.run_with_args([
    "check", "--spec", spec_path, "--out", out_dir, "--module", "acme/cli_test",
  ])
  assert_eq(cc2, 1)
  assert_true(diff_lines.join("\n").contains("modified: ops_alpha.mbt"))

  // 5. Regenerate ignoring /beta -> ops_beta.mbt is removed as stale, hand-written ext/helper.mbt preserved!
  let (gc2, glines2) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_dir, "--module", "acme/cli_test",
    "--ignore-path", "/beta",
  ])
  assert_eq(gc2, 0)
  assert_true(
    glines2.join("\n").contains("Removed stale generated file: ops_beta.mbt"),
  )
  assert_eq(@fs.path_exists(out_dir + "/ops_beta.mbt"), false)
  assert_eq(@fs.path_exists(hand_written), true)
  assert_eq(@fs.read_file_to_string(hand_written), "// hand-written\n")

  // 6. Check passes again with matching --ignore-path
  let (cc3, _) = @cli.run_with_args([
    "check", "--spec", spec_path, "--out", out_dir, "--module", "acme/cli_test",
    "--ignore-path", "/beta",
  ])
  assert_eq(cc3, 0)
}

///|
async test "CLI diff supports --open-enums, strict diagnostics, and path-jailed external refs" {
  let base = "/tmp/openapi_moonbit_cli_sec_test"
  @cli.ensure_dir_recursive(base)
  let old_spec = base + "/old.yaml"
  let new_spec = base + "/new.yaml"
  let bad_ref_spec = base + "/escape.yaml"
  let spec_old =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Diff API
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Color:
    #|      type: string
    #|      enum: [red, blue]
  let spec_new =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Diff API
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Color:
    #|      type: string
    #|      enum: [red, blue, green]
  @fs.write_string_to_file(old_spec, spec_old)
  @fs.write_string_to_file(new_spec, spec_new)

  // Closed enum by default -> adding a variant is breaking
  let (c1, _) = @cli.run_with_args([
    "diff", "--old", old_spec, "--new", new_spec, "--fail-on-breaking",
  ])
  assert_eq(c1, 1)

  // With --open-enums -> adding a variant is non-breaking
  let (c2, _) = @cli.run_with_args([
    "diff", "--old", old_spec, "--new", new_spec, "--open-enums", "--fail-on-breaking",
  ])
  assert_eq(c2, 0)

  // External $ref traversal outside spec directory is rejected
  let spec_escape =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Escape API
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Secret:
    #|      $ref: "../../etc/passwd"
  @fs.write_string_to_file(bad_ref_spec, spec_escape)
  let (c3, lines3) = @cli.run_with_args(["inspect", "--spec", bad_ref_spec])
  assert_eq(c3, 1)
  assert_true(lines3.join("\n").contains("escapes spec root"))
}

///|
async fn exec_cmd(
  cmd : String,
  args : Array[String],
  cwd? : String,
) -> (Int32, String, String) {
  let (out_r, out_w) = @process.read_from_process()
  let (err_r, err_w) = @process.read_from_process()
  let mut out_text = ""
  let mut err_text = ""
  let mut code : Int32 = 0
  @async.with_task_group(group => {
    let proc = match cwd {
      Some(dir) =>
        @process.spawn(
          group,
          cmd,
          args[:],
          cwd=dir,
          stdout=@process.Shared(out_w),
          stderr=@process.Shared(err_w),
        )
      None =>
        @process.spawn(
          group,
          cmd,
          args[:],
          stdout=@process.Shared(out_w),
          stderr=@process.Shared(err_w),
        )
    }
    out_w.close()
    err_w.close()
    group.spawn_bg(() => {
      defer err_r.close()
      let b = err_r.read_all() catch { _ => return }
      err_text = @utf8.decode_lossy(b[:])
    })
    let out_b = {
      defer out_r.close()
      out_r.read_all()
    }
    out_text = @utf8.decode_lossy(out_b[:])
    code = proc.wait()
  })
  (code, out_text, err_text)
}

///|
async test "Phase 7 kitchen-sink generated client compiles on all targets and passes generated tests" {
  // Locate workspace root containing `openapi_client_runtime/moon.mod`
  let (pwd_code, pwd_out, _) = exec_cmd("pwd", [])
  assert_eq(pwd_code, 0)
  let cwd = pwd_out.trim().to_owned()
  let repo_root = if @fs.path_exists(cwd + "/openapi_client_runtime/moon.mod") {
    cwd
  } else if @fs.path_exists(cwd + "/../openapi_client_runtime/moon.mod") {
    cwd + "/.."
  } else {
    fail("could not locate workspace root from " + cwd)
  }

  let work_dir = "/tmp/openapi_phase7_e2e_compile"
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  @cli.ensure_dir_recursive(work_dir)

  let spec_path = work_dir + "/kitchen_sink.yaml"
  let out_dir = work_dir + "/phase7_client"
  let kitchen_sink_yaml =
    #|openapi: "3.1.0"
    #|info:
    #|  title: Phase 7 Kitchen Sink API
    #|  version: "1.0.0"
    #|servers:
    #|  - url: "https://{env}.api.example.test/{basePath}"
    #|    description: Primary
    #|    variables:
    #|      env:
    #|        default: prod
    #|        enum: [prod, staging]
    #|      basePath:
    #|        default: v1
    #|  - url: "https://sandbox.example.test"
    #|    description: Sandbox
    #|security:
    #|  - BearerAuth: []
    #|$defs:
    #|  CyclicNode:
    #|    type: object
    #|    required: [label]
    #|    properties:
    #|      label:
    #|        type: string
    #|      next:
    #|        $ref: "#/$defs/CyclicNode"
    #|components:
    #|  securitySchemes:
    #|    BearerAuth:
    #|      type: http
    #|      scheme: bearer
    #|    BasicAuth:
    #|      type: http
    #|      scheme: basic
    #|    DigestAuth:
    #|      type: http
    #|      scheme: digest
    #|    ApiKeyHdr:
    #|      type: apiKey
    #|      in: header
    #|      name: X-Api-Key
    #|    OAuthMain:
    #|      type: oauth2
    #|      flows:
    #|        clientCredentials:
    #|          tokenUrl: https://auth.example.test/token
    #|          scopes: {}
    #|  schemas:
    #|    ScalarOrNull:
    #|      type: ["string", "integer", "null"]
    #|    ValidatedItem:
    #|      type: object
    #|      required: [name, score, tags, created_at]
    #|      properties:
    #|        id:
    #|          type: string
    #|          readOnly: true
    #|        secret:
    #|          type: string
    #|          writeOnly: true
    #|        name:
    #|          type: string
    #|          minLength: 1
    #|          maxLength: 50
    #|        score:
    #|          type: number
    #|          minimum: .5
    #|          maximum: +100
    #|          multipleOf: 0.5
    #|        tags:
    #|          type: array
    #|          minItems: 1
    #|          uniqueItems: true
    #|          items:
    #|            type: string
    #|        created_at:
    #|          type: string
    #|          format: date-time
    #|        node:
    #|          $ref: "#/$defs/CyclicNode"
    #|    ActionEvent:
    #|      oneOf:
    #|        - type: object
    #|          required: [kind, server_ts]
    #|          properties:
    #|            kind:
    #|              const: ping
    #|            server_ts:
    #|              type: integer
    #|              readOnly: true
    #|        - type: object
    #|          required: [kind, payload]
    #|          properties:
    #|            kind:
    #|              const: data
    #|            payload:
    #|              type: string
    #|    DefaultOnlyModel:
    #|      type: object
    #|      required: [ok]
    #|      properties:
    #|        ok:
    #|          type: boolean
    #|    ErrorDetail:
    #|      type: object
    #|      required: [code, detail]
    #|      properties:
    #|        code:
    #|          type: string
    #|        detail:
    #|          type: string
    #|    StreamChunk:
    #|      type: object
    #|      required: [seq]
    #|      properties:
    #|        seq:
    #|          type: integer
    #|paths:
    #|  /items:
    #|    post:
    #|      operationId: createItem
    #|      tags: [Items]
    #|      servers:
    #|        - url: "https://write.api.example.test"
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: "#/components/schemas/ValidatedItem"
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          headers:
    #|            X-Ids:
    #|              required: true
    #|              schema:
    #|                type: array
    #|                items:
    #|                  type: integer
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/ValidatedItem"
    #|        "400":
    #|          description: bad request
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/ErrorDetail"
    #|  /events:
    #|    post:
    #|      operationId: postEvent
    #|      tags: [Items]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: "#/components/schemas/ActionEvent"
    #|      responses:
    #|        default:
    #|          description: default-only response
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/DefaultOnlyModel"
    #|  /form:
    #|    post:
    #|      operationId: submitForm
    #|      tags: [Forms]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/x-www-form-urlencoded:
    #|            schema:
    #|              type: object
    #|              required: [title, labels]
    #|              properties:
    #|                title:
    #|                  type: string
    #|                labels:
    #|                  type: array
    #|                  items:
    #|                    type: string
    #|      responses:
    #|        "204":
    #|          description: no content
    #|  /xml:
    #|    post:
    #|      operationId: submitXml
    #|      tags: [Forms]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/xml:
    #|            schema:
    #|              type: string
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            text/plain:
    #|              schema:
    #|                type: string
    #|  /upload:
    #|    post:
    #|      operationId: uploadMultipart
    #|      tags: [Forms]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          multipart/form-data:
    #|            schema:
    #|              type: object
    #|              required: [meta, file]
    #|              properties:
    #|                meta:
    #|                  type: string
    #|                file:
    #|                  type: string
    #|                  format: binary
    #|            encoding:
    #|              meta:
    #|                contentType: application/xml
    #|              file:
    #|                contentType: image/png
    #|      responses:
    #|        "204":
    #|          description: uploaded
    #|  /stream/sse:
    #|    get:
    #|      operationId: streamSse
    #|      tags: [Streaming]
    #|      responses:
    #|        "200":
    #|          description: sse
    #|          headers:
    #|            X-Stream-Id:
    #|              required: true
    #|              schema:
    #|                type: string
    #|          content:
    #|            text/event-stream:
    #|              schema:
    #|                type: string
    #|        "400":
    #|          description: bad stream request
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/ErrorDetail"
    #|  /stream/ndjson:
    #|    get:
    #|      operationId: streamNdjson
    #|      tags: [Streaming]
    #|      responses:
    #|        "200":
    #|          description: ndjson
    #|          content:
    #|            application/x-ndjson:
    #|              schema:
    #|                $ref: "#/components/schemas/StreamChunk"
    #|  /stream/bin:
    #|    get:
    #|      operationId: streamBinary
    #|      tags: [Streaming]
    #|      x-moonbit-stream: binary
    #|      responses:
    #|        "200":
    #|          description: binary stream
    #|          content:
    #|            application/octet-stream:
    #|              schema:
    #|                type: string
    #|                format: binary
  @fs.write_string_to_file(spec_path, kitchen_sink_yaml)

  let (gen_code, gen_lines) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_dir, "--module", "acme/phase7_e2e",
    "--emit-validators", "--emit-typed-errors", "--emit-tests", "--format-override",
    "date-time=String",
  ])
  if gen_code != 0 {
    fail("generate failed: " + gen_lines.join("\n"))
  }

  // Wire into an isolated temp workspace sharing the local runtime & cached mooncakes
  @fs.write_string_to_file(
    work_dir + "/moon.work",
    "members = [\n  \"./openapi_client_runtime\",\n  \"./phase7_client\",\n]\n",
  )
  let (ln1, _, ln1_err) = exec_cmd("ln", [
    "-s",
    repo_root + "/openapi_client_runtime",
    work_dir + "/openapi_client_runtime",
  ])
  if ln1 != 0 {
    fail("ln runtime failed: " + ln1_err)
  }
  if @fs.path_exists(repo_root + "/.mooncakes") {
    let (ln2, _, ln2_err) = exec_cmd("ln", [
      "-s",
      repo_root + "/.mooncakes",
      work_dir + "/.mooncakes",
    ])
    if ln2 != 0 {
      fail("ln .mooncakes failed: " + ln2_err)
    }
  }

  // 1. Compile-check generated client across ALL backends (wasm, wasm-gc, js, native)
  let (chk_code, chk_out, chk_err) = exec_cmd(
    "moon",
    ["check", "--target", "all", "--deny-warn"],
    cwd=work_dir,
  )
  if chk_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail(
      "moon check --target all failed:\nstdout:\n" +
      chk_out +
      "\nstderr:\n" +
      chk_err,
    )
  }

  // 2. Run the generated gentests/ suite on native AND bare default wasm target
  for
    cmd_args in [
      ["test", "--target", "native", "phase7_client/gentests"],
      ["test", "phase7_client/gentests"],
    ] {
    let (tst_code, tst_out, tst_err) = exec_cmd("moon", cmd_args, cwd=work_dir)
    let combined = tst_out + "\n" + tst_err
    if tst_code != 0 ||
      combined.contains("Total tests: 0") ||
      combined.contains("no test entry found") {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail(
        "moon " +
        cmd_args.join(" ") +
        " on generated Phase 7 client failed:\nstdout:\n" +
        tst_out +
        "\nstderr:\n" +
        tst_err,
      )
    }
  }
  ignore(exec_cmd("rm", ["-rf", work_dir]))
}

///|
async test "externally-tagged oneOf generated client compiles on all targets and round-trips codecs (issue #1)" {
  let (pwd_code, pwd_out, _) = exec_cmd("pwd", [])
  assert_eq(pwd_code, 0)
  let cwd = pwd_out.trim().to_owned()
  let repo_root = if @fs.path_exists(cwd + "/openapi_client_runtime/moon.mod") {
    cwd
  } else if @fs.path_exists(cwd + "/../openapi_client_runtime/moon.mod") {
    cwd + "/.."
  } else {
    fail("could not locate workspace root from " + cwd)
  }
  let work_dir = "/tmp/openapi_moonbit_ext_tagged_e2e_test"
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  @cli.ensure_dir_recursive(work_dir)
  let spec_path = work_dir + "/golem16.json"
  let out_dir = work_dir + "/golem_client"
  let spec_json =
    #|{
    #|  "openapi": "3.1.0",
    #|  "info": { "title": "Golem 1.6 External Tagged E2E", "version": "1.6.0" },
    #|  "components": {
    #|    "schemas": {
    #|      "GeoPoint": {
    #|        "type": "object",
    #|        "required": ["lat", "lon"],
    #|        "properties": {
    #|          "lat": { "type": "number" },
    #|          "lon": { "type": "number" }
    #|        }
    #|      },
    #|      "Input_ApiError": {
    #|        "title": "ApiError",
    #|        "example": { "NotFound": "entity 42 not found" },
    #|        "oneOf": [
    #|          { "type": "object", "additionalProperties": false, "required": ["Forbidden"], "properties": { "Forbidden": { "type": "string" } } },
    #|          { "type": "object", "additionalProperties": false, "required": ["NotFound"], "properties": { "NotFound": { "type": "string" } } },
    #|          { "type": "object", "additionalProperties": false, "required": ["Validation"], "properties": { "Validation": { "type": "string" } } },
    #|          { "type": "object", "additionalProperties": false, "required": ["Conflict"], "properties": { "Conflict": { "type": "string" } } },
    #|          { "type": "object", "additionalProperties": false, "required": ["Upstream"], "properties": { "Upstream": { "type": "string" } } }
    #|        ]
    #|      },
    #|      "Input_StringPatch": {
    #|        "title": "StringPatch",
    #|        "example": { "Set": "hello" },
    #|        "oneOf": [
    #|          { "const": "Keep" },
    #|          { "type": "object", "additionalProperties": false, "required": ["Set"], "properties": { "Set": { "type": "string" } } },
    #|          { "const": "Clear" }
    #|        ]
    #|      },
    #|      "GeoPointPatch": {
    #|        "title": "GeoPointPatch",
    #|        "oneOf": [
    #|          { "type": "string", "enum": ["Keep"] },
    #|          { "type": "object", "additionalProperties": false, "required": ["Set"], "properties": { "Set": { "$ref": "#/components/schemas/GeoPoint" } } },
    #|          { "type": "string", "enum": ["Clear"] }
    #|        ]
    #|      },
    #|      "NullablePatch": {
    #|        "oneOf": [
    #|          { "const": "Keep" },
    #|          { "type": "object", "additionalProperties": false, "required": ["Set"], "properties": { "Set": { "type": "string" } } },
    #|          { "type": "null" }
    #|        ]
    #|      },
    #|      "OpenPatch": {
    #|        "x-moonbit-open": true,
    #|        "oneOf": [
    #|          { "const": "Keep" },
    #|          { "type": "object", "additionalProperties": false, "required": ["Set"], "properties": { "Set": { "type": "integer", "format": "int64" } } }
    #|        ]
    #|      },
    #|      "OpenAllObj": {
    #|        "x-moonbit-open": true,
    #|        "oneOf": [
    #|          { "type": "object", "additionalProperties": false, "required": ["A"], "properties": { "A": { "type": "string" } } },
    #|          { "type": "object", "additionalProperties": false, "required": ["B"], "properties": { "B": { "type": "boolean" } } }
    #|        ]
    #|      }
    #|    }
    #|  },
    #|  "paths": {
    #|    "/patch": {
    #|      "post": {
    #|        "operationId": "applyPatch",
    #|        "tags": ["Patches"],
    #|        "requestBody": {
    #|          "required": true,
    #|          "content": {
    #|            "application/json": {
    #|              "schema": { "$ref": "#/components/schemas/Input_StringPatch" }
    #|            }
    #|          }
    #|        },
    #|        "responses": {
    #|          "200": {
    #|            "description": "ok",
    #|            "content": {
    #|              "application/json": {
    #|                "schema": { "$ref": "#/components/schemas/GeoPointPatch" }
    #|              }
    #|            }
    #|          },
    #|          "400": {
    #|            "description": "error",
    #|            "content": {
    #|              "application/json": {
    #|                "schema": { "$ref": "#/components/schemas/Input_ApiError" }
    #|              }
    #|            }
    #|          }
    #|        }
    #|      }
    #|    }
    #|  }
    #|}
  @fs.write_string_to_file(spec_path, spec_json)

  // Must succeed WITHOUT --lenient!
  let (gen_code, gen_lines) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_dir, "--module", "acme/golem_ext_e2e",
    "--emit-typed-errors", "--emit-tests",
  ])
  if gen_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("generate without --lenient failed: " + gen_lines.join("\n"))
  }

  // Add runtime codec round-trip + negative decode tests to the generated client
  let runtime_test_mbt =
    #|///|
    #|fn[T : @cjson.FromJson] decode_str(raw : String) -> T raise {
    #|  let j = @rjson.parse_json(raw)
    #|  @cjson.FromJson::from_json(j, @rjson.JsonReader::root(j).context())
    #|}
    #|
    #|///|
    #|test "InputApiError round-trip and strict rejection" {
    #|  let cases : Array[(@model.InputApiError, String)] = [
    #|    (@model.InputApiError::Forbidden("no"), "{\"Forbidden\":\"no\"}"),
    #|    (@model.InputApiError::NotFound("gone"), "{\"NotFound\":\"gone\"}"),
    #|    (@model.InputApiError::Validation("bad"), "{\"Validation\":\"bad\"}"),
    #|    (@model.InputApiError::Conflict("dup"), "{\"Conflict\":\"dup\"}"),
    #|    (@model.InputApiError::Upstream("502"), "{\"Upstream\":\"502\"}"),
    #|  ]
    #|  for pair in cases {
    #|    let (val, expected) = pair
    #|    assert_eq(val.to_json().stringify(), expected)
    #|    let decoded : @model.InputApiError = decode_str(expected)
    #|    assert_eq(decoded, val)
    #|  }
    #|  // Reject empty object, multi-key object, bare string, and unknown key
    #|  let bad_inputs = [
    #|    "{}",
    #|    "{\"Forbidden\":\"a\",\"NotFound\":\"b\"}",
    #|    "\"Forbidden\"",
    #|    "{\"Unknown\":\"x\"}",
    #|    "123",
    #|  ]
    #|  for bad in bad_inputs {
    #|    let res : Result[@model.InputApiError, Error] = try Ok(decode_str(bad)) catch {
    #|      e => Err(e)
    #|    }
    #|    assert_true(res is Err(_))
    #|  }
    #|}
    #|
    #|///|
    #|test "InputStringPatch and GeoPointPatch round-trip, negative cases, and RFC 6901 error path" {
    #|  let keep : @model.InputStringPatch = decode_str("\"Keep\"")
    #|  assert_eq(keep, @model.InputStringPatch::Keep)
    #|  assert_eq(keep.to_json().stringify(), "\"Keep\"")
    #|
    #|  let set_v : @model.InputStringPatch = decode_str("{\"Set\":\"hello\"}")
    #|  assert_eq(set_v, @model.InputStringPatch::Set("hello"))
    #|  assert_eq(set_v.to_json().stringify(), "{\"Set\":\"hello\"}")
    #|
    #|  let clear : @model.InputStringPatch = decode_str("\"Clear\"")
    #|  assert_eq(clear, @model.InputStringPatch::Clear)
    #|  assert_eq(clear.to_json().stringify(), "\"Clear\"")
    #|
    #|  let geo : @model.GeoPointPatch = decode_str("{\"Set\":{\"lat\":47.5,\"lon\":19.0}}")
    #|  assert_eq(geo, @model.GeoPointPatch::Set({ lat: 47.5, lon: 19.0 }))
    #|  let geo_round : @model.GeoPointPatch = decode_str(geo.to_json().stringify())
    #|  assert_eq(geo_round, geo)
    #|
    #|  // Unit tag sent as object and object tag sent as bare string must both fail
    #|  let bad_cases = [
    #|    "{\"Keep\":null}",
    #|    "\"Set\"",
    #|    "\"Other\"",
    #|    "{}",
    #|    "{\"Set\":\"a\",\"Clear\":\"b\"}",
    #|    "42",
    #|  ]
    #|  for bad in bad_cases {
    #|    let res : Result[@model.InputStringPatch, Error] = try Ok(decode_str(bad)) catch {
    #|      e => Err(e)
    #|    }
    #|    assert_true(res is Err(_))
    #|  }
    #|
    #|  // Bad payload type reports RFC 6901 path /Set
    #|  let bad_payload : Result[@model.InputStringPatch, Error] = try
    #|    Ok(decode_str("{\"Set\":123}"))
    #|  catch {
    #|    e => Err(e)
    #|  }
    #|  match bad_payload {
    #|    Err(e) => assert_true(e.to_string().contains("/Set"))
    #|    Ok(_) => fail("expected decode error for {\"Set\":123}")
    #|  }
    #|}
    #|
    #|///|
    #|test "open and nullable externally-tagged enums round-trip" {
    #|  let open_known : @model.OpenPatch = decode_str("{\"Set\":9007199254740993}")
    #|  assert_eq(open_known, @model.OpenPatch::Set(9007199254740993L))
    #|  assert_eq(open_known.to_json().stringify(), "{\"Set\":9007199254740993}")
    #|
    #|  let open_unk_str : @model.OpenPatch = decode_str("\"FutureUnit\"")
    #|  assert_eq(open_unk_str.to_json().stringify(), "\"FutureUnit\"")
    #|
    #|  let open_unk_obj : @model.OpenPatch = decode_str("{\"FutureObj\":[1,2]}")
    #|  assert_eq(open_unk_obj.to_json().stringify(), "{\"FutureObj\":[1,2]}")
    #|
    #|  let open_all_obj_str : @model.OpenAllObj = decode_str("\"FutureUnit\"")
    #|  assert_eq(open_all_obj_str.to_json().stringify(), "\"FutureUnit\"")
    #|
    #|  // Open enums still reject malformed shapes ({} and numbers)
    #|  let bad_empty : Result[@model.OpenPatch, Error] = try Ok(decode_str("{}")) catch {
    #|    e => Err(e)
    #|  }
    #|  assert_true(bad_empty is Err(_))
    #|  let bad_num : Result[@model.OpenPatch, Error] = try Ok(decode_str("99")) catch {
    #|    e => Err(e)
    #|  }
    #|  assert_true(bad_num is Err(_))
    #|}
    #|
  @fs.write_string_to_file(
    out_dir + "/gentests/external_tagged_runtime_test.mbt",
    runtime_test_mbt,
  )

  @fs.write_string_to_file(
    work_dir + "/moon.work",
    "members = [\n  \"./openapi_client_runtime\",\n  \"./golem_client\",\n]\n",
  )
  let (ln1, _, ln1_err) = exec_cmd("ln", [
    "-s",
    repo_root + "/openapi_client_runtime",
    work_dir + "/openapi_client_runtime",
  ])
  if ln1 != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("ln runtime failed: " + ln1_err)
  }
  if @fs.path_exists(repo_root + "/.mooncakes") {
    let (ln2, _, ln2_err) = exec_cmd("ln", [
      "-s",
      repo_root + "/.mooncakes",
      work_dir + "/.mooncakes",
    ])
    if ln2 != 0 {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail("ln .mooncakes failed: " + ln2_err)
    }
  }

  let (chk_code, chk_out, chk_err) = exec_cmd(
    "moon",
    ["check", "--target", "all", "--deny-warn"],
    cwd=work_dir,
  )
  if chk_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail(
      "moon check --target all failed:\nstdout:\n" +
      chk_out +
      "\nstderr:\n" +
      chk_err,
    )
  }

  let (tst_code, tst_out, tst_err) = exec_cmd(
    "moon",
    ["test", "--target", "native", "golem_client/gentests"],
    cwd=work_dir,
  )
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  if tst_code != 0 {
    fail(
      "moon test on externally-tagged generated client failed:\nstdout:\n" +
      tst_out +
      "\nstderr:\n" +
      tst_err,
    )
  }
}

///|
async test "generated ApiError (including WebSocket) compiles on all targets and formats via Show (issue #2)" {
  let (pwd_code, pwd_out, _) = exec_cmd("pwd", [])
  assert_eq(pwd_code, 0)
  let cwd = pwd_out.trim().to_owned()
  let repo_root = if @fs.path_exists(cwd + "/openapi_client_runtime/moon.mod") {
    cwd
  } else if @fs.path_exists(cwd + "/../openapi_client_runtime/moon.mod") {
    cwd + "/.."
  } else {
    fail("could not locate workspace root from " + cwd)
  }
  let work_dir = "/tmp/openapi_moonbit_error_show_e2e_test"
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  @cli.ensure_dir_recursive(work_dir)
  let spec_path = work_dir + "/ws_show.yaml"
  let out_dir = work_dir + "/ws_show_client"
  let spec_yaml =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Error Show E2E
    #|  version: "1.0.0"
    #|servers:
    #|  - url: https://api.example.test
    #|    description: Api
    #|  - url: https://ws.example.test
    #|    description: WebSocket
    #|paths:
    #|  /ping:
    #|    get:
    #|      operationId: ping
    #|      responses:
    #|        "200":
    #|          description: ok
    #|  /ws:
    #|    get:
    #|      operationId: connectWs
    #|      responses:
    #|        "101":
    #|          description: websocket upgrade
  @fs.write_string_to_file(spec_path, spec_yaml)

  let (gen_code, gen_lines) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_dir, "--module", "acme/ws_show_e2e",
    "--emit-tests",
  ])
  if gen_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("generate failed: " + gen_lines.join("\n"))
  }

  let (fmt_code, fmt_out, fmt_err) = exec_cmd(
    "moon",
    ["fmt", "--check"],
    cwd=out_dir,
  )
  if fmt_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail(
      "moon fmt --check on ws_show_client failed:\nstdout:\n" +
      fmt_out +
      "\nstderr:\n" +
      fmt_err,
    )
  }

  let show_test_mbt =
    #|///|
    #|test "generated ApiError implements Show and to_string for all variants" {
    #|  let t_err : @client.ApiError = @client.ApiError::Transport(
    #|    @runtime.TransportError::Network("dns failed"),
    #|  )
    #|  assert_eq(t_err.to_string(), "Network error: dns failed")
    #|  assert_eq("Request failed: \{t_err}", "Request failed: Network error: dns failed")
    #|
    #|  let timeout_err : @client.ApiError = @client.ApiError::Transport(
    #|    @runtime.TransportError::Timeout,
    #|  )
    #|  assert_eq("\{timeout_err}", "Request timed out")
    #|
    #|  let dec_err : @client.ApiError = @client.ApiError::Decode(
    #|    status=200,
    #|    message="expected string at /id",
    #|    body="{}",
    #|  )
    #|  assert_eq(
    #|    dec_err.to_string(),
    #|    "Failed to decode response (HTTP 200): expected string at /id",
    #|  )
    #|  let dec_empty : @client.ApiError = @client.ApiError::Decode(
    #|    status=200,
    #|    message="",
    #|    body="",
    #|  )
    #|  assert_eq(dec_empty.to_string(), "Failed to decode response (HTTP 200)")
    #|
    #|  let param_err : @client.ApiError = @client.ApiError::InvalidParam(
    #|    name="petId",
    #|    message="missing path parameter",
    #|  )
    #|  assert_eq(
    #|    param_err.to_string(),
    #|    "Invalid parameter 'petId': missing path parameter",
    #|  )
    #|  let param_empty : @client.ApiError = @client.ApiError::InvalidParam(
    #|    name="petId",
    #|    message="",
    #|  )
    #|  assert_eq(param_empty.to_string(), "Invalid parameter 'petId'")
    #|
    #|  let api_err : @client.ApiError = @client.ApiError::Api(
    #|    status=404,
    #|    body="not found",
    #|    parsed=None,
    #|  )
    #|  assert_eq(api_err.to_string(), "API error (HTTP 404): not found")
    #|  assert_eq("Oops: \{api_err}", "Oops: API error (HTTP 404): not found")
    #|  let api_empty : @client.ApiError = @client.ApiError::Api(
    #|    status=500,
    #|    body="  \r\n  ",
    #|    parsed=None,
    #|  )
    #|  assert_eq(api_empty.to_string(), "API error (HTTP 500)")
    #|  let api_nl : @client.ApiError = @client.ApiError::Api(
    #|    status=400,
    #|    body="bad request\n",
    #|    parsed=None,
    #|  )
    #|  assert_eq(api_nl.to_string(), "API error (HTTP 400): bad request")
    #|
    #|  let ws_err : @client.ApiError = @client.ApiError::WebSocket(
    #|    @ws.WsError::Closed(code=1006, reason="abnormal closure"),
    #|  )
    #|  assert_eq(ws_err.to_string(), "WebSocket closed (code 1006): abnormal closure")
    #|  assert_eq("WS failed: \{ws_err}", "WS failed: WebSocket closed (code 1006): abnormal closure")
    #|
    #|  let erased : Error = api_err
    #|  assert_eq(erased.to_string(), "API error (HTTP 404): not found")
    #|}
    #|
  @fs.write_string_to_file(
    out_dir + "/gentests/error_show_test.mbt",
    show_test_mbt,
  )

  @fs.write_string_to_file(
    work_dir + "/moon.work",
    "members = [\n  \"./openapi_client_runtime\",\n  \"./ws_show_client\",\n]\n",
  )
  let (ln1, _, ln1_err) = exec_cmd("ln", [
    "-s",
    repo_root + "/openapi_client_runtime",
    work_dir + "/openapi_client_runtime",
  ])
  if ln1 != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("ln runtime failed: " + ln1_err)
  }
  if @fs.path_exists(repo_root + "/.mooncakes") {
    let (ln2, _, ln2_err) = exec_cmd("ln", [
      "-s",
      repo_root + "/.mooncakes",
      work_dir + "/.mooncakes",
    ])
    if ln2 != 0 {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail("ln .mooncakes failed: " + ln2_err)
    }
  }

  let (chk_code, chk_out, chk_err) = exec_cmd(
    "moon",
    ["check", "--target", "all", "--deny-warn"],
    cwd=work_dir,
  )
  if chk_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail(
      "moon check --target all failed:\nstdout:\n" +
      chk_out +
      "\nstderr:\n" +
      chk_err,
    )
  }

  let (tst_code, tst_out, tst_err) = exec_cmd(
    "moon",
    ["test", "--target", "native", "ws_show_client/gentests"],
    cwd=work_dir,
  )
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  if tst_code != 0 {
    fail(
      "moon test on ws_show_client failed:\nstdout:\n" +
      tst_out +
      "\nstderr:\n" +
      tst_err,
    )
  }
}

///|
fn collect_diagnostics_for_dirs(
  jsonl : String,
  dir_markers : Array[String],
) -> Array[String] {
  let out : Array[String] = []
  for line_view in jsonl.split("\n") {
    let line = line_view.trim().to_owned()
    if line.is_empty() || !line.has_prefix("{") {
      continue
    }
    try @json.parse(line) catch {
      _ => ()
    } noraise {
      {
        "$message_type": String("diagnostic"),
        "path": String(path),
        "message": String(msg),
        ..
      } =>
        if dir_markers.iter().any(m => path.contains(m)) {
          out.push("\{path}: \{msg}")
        }
      _ => ()
    }
  }
  out
}

///|
async test "generated clients compile with zero Warning [0073] under +unnecessary_annotation even with shadowing enums (issue #3)" {
  let (pwd_code, pwd_out, _) = exec_cmd("pwd", [])
  assert_eq(pwd_code, 0)
  let cwd = pwd_out.trim().to_owned()
  let repo_root = if @fs.path_exists(cwd + "/openapi_client_runtime/moon.mod") {
    cwd
  } else if @fs.path_exists(cwd + "/../openapi_client_runtime/moon.mod") {
    cwd + "/.."
  } else {
    fail("could not locate workspace root from " + cwd)
  }
  let work_dir = "/tmp/openapi_moonbit_w73_e2e_test"
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  @cli.ensure_dir_recursive(work_dir)
  let spec_path = work_dir + "/w73_spec.yaml"
  let out_default = work_dir + "/w73_default"
  let out_tristate = work_dir + "/w73_tristate"
  let spec_yaml =
    #|openapi: "3.1.0"
    #|info:
    #|  title: Warning 0073 E2E API
    #|  version: "1.0.0"
    #|servers:
    #|  - url: "https://{env}.api.example.test/{mode}"
    #|    description: None
    #|    variables:
    #|      env:
    #|        default: none
    #|        enum:
    #|          - "none"
    #|          - "some"
    #|          - "bearer"
    #|          - "simple"
    #|          - "form"
    #|          - "missing_path_param"
    #|          - "invalid_value"
    #|          - "transport"
    #|          - "api"
    #|          - "value"
    #|          - "absent"
    #|          - "null"
    #|          - "status200"
    #|          - "status400"
    #|          - "default"
    #|      mode:
    #|        default: v1
    #|  - url: "https://some.example.test"
    #|    description: Some
    #|security:
    #|  - BearerAuth: []
    #|components:
    #|  securitySchemes:
    #|    BearerAuth:
    #|      type: http
    #|      scheme: bearer
    #|    BasicAuth:
    #|      type: http
    #|      scheme: basic
    #|    ApiKeyHdr:
    #|      type: apiKey
    #|      in: header
    #|      name: X-Api-Key
    #|    ApiKeyQry:
    #|      type: apiKey
    #|      in: query
    #|      name: api_key
    #|    ApiKeyCk:
    #|      type: apiKey
    #|      in: cookie
    #|      name: sid
    #|  schemas:
    #|    Shadow1:
    #|      type: string
    #|      example: "none"
    #|      enum: ["none", "some", "absent", "null", "value", "string", "object", "keep", "set"]
    #|    Shadow2:
    #|      type: string
    #|      example: "some"
    #|      enum: ["none", "some", "absent", "null", "value", "string", "object", "keep", "set"]
    #|    SameFieldA:
    #|      type: object
    #|      required: [id]
    #|      properties:
    #|        id: { type: string }
    #|    SameFieldB:
    #|      type: object
    #|      required: [id]
    #|      properties:
    #|        id: { type: string }
    #|    EmptyRec:
    #|      type: object
    #|      properties:
    #|        hidden:
    #|          type: string
    #|          x-moonbit-ignore: true
    #|    RichRec:
    #|      type: object
    #|      required: [id, req_null, opt_list, opt_map]
    #|      example:
    #|        id: "abc"
    #|        req_null: null
    #|        opt_list: ["a", null]
    #|        opt_map: { "x": 1, "y": null }
    #|      properties:
    #|        id:
    #|          type: string
    #|          minLength: 1
    #|        req_null:
    #|          type: ["string", "null"]
    #|        opt_str:
    #|          type: string
    #|          minLength: 1
    #|        opt_nullable:
    #|          type: ["string", "null"]
    #|          example: "hi"
    #|        opt_list:
    #|          type: array
    #|          example: ["a", null]
    #|          items:
    #|            type: ["string", "null"]
    #|        opt_map:
    #|          type: object
    #|          example: { "k": 1, "m": null }
    #|          additionalProperties:
    #|            type: ["integer", "null"]
    #|            format: int64
    #|    TaggedMsg:
    #|      oneOf:
    #|        - type: object
    #|          required: [kind]
    #|          properties:
    #|            kind: { const: none }
    #|        - type: object
    #|          required: [kind, note]
    #|          properties:
    #|            kind: { const: some }
    #|            note: { type: ["string", "null"] }
    #|    ExtPatch:
    #|      example:
    #|        Set: null
    #|      oneOf:
    #|        - const: None
    #|        - type: object
    #|          additionalProperties: false
    #|          required: [Set]
    #|          properties:
    #|            Set: { type: ["string", "null"] }
    #|        - const: Some
    #|    UntaggedVal:
    #|      example: "hello"
    #|      oneOf:
    #|        - type: string
    #|        - type: integer
    #|    FilterObj:
    #|      type: object
    #|      required: [k]
    #|      properties:
    #|        k: { type: string }
    #|        v: { type: string }
    #|        nv: { type: ["string", "null"] }
    #|paths:
    #|  /items/{id}/{lbl}/{obj}:
    #|    post:
    #|      operationId: processItem
    #|      tags: [Items]
    #|      parameters:
    #|        - name: id
    #|          in: path
    #|          required: true
    #|          schema: { type: string }
    #|        - name: lbl
    #|          in: path
    #|          required: true
    #|          style: label
    #|          schema: { type: string }
    #|        - name: obj
    #|          in: path
    #|          required: true
    #|          schema: { $ref: "#/components/schemas/FilterObj" }
    #|        - name: q_opt
    #|          in: query
    #|          required: false
    #|          schema: { type: string }
    #|        - name: q_arr
    #|          in: query
    #|          required: false
    #|          style: pipeDelimited
    #|          schema:
    #|            type: array
    #|            items: { type: integer }
    #|        - name: same_a
    #|          in: query
    #|          required: true
    #|          schema: { $ref: "#/components/schemas/SameFieldA" }
    #|        - name: same_b
    #|          in: query
    #|          required: true
    #|          schema: { $ref: "#/components/schemas/SameFieldB" }
    #|        - name: X-Opt
    #|          in: header
    #|          required: false
    #|          schema: { type: string }
    #|        - name: ck
    #|          in: cookie
    #|          required: false
    #|          schema: { type: string }
    #|      requestBody:
    #|        required: false
    #|        content:
    #|          application/json:
    #|            schema: { $ref: "#/components/schemas/RichRec" }
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          headers:
    #|            X-Req:
    #|              required: true
    #|              schema: { type: string }
    #|            X-Opt-Str:
    #|              required: false
    #|              schema: { type: string }
    #|            X-Opt-Int:
    #|              required: false
    #|              schema: { type: integer }
    #|            X-Opt-List:
    #|              required: false
    #|              schema:
    #|                type: array
    #|                items: { type: ["string", "null"] }
    #|          content:
    #|            application/json:
    #|              schema: { $ref: "#/components/schemas/RichRec" }
    #|        "201":
    #|          description: tagged
    #|          content:
    #|            application/json:
    #|              schema: { $ref: "#/components/schemas/TaggedMsg" }
    #|        "204":
    #|          description: empty
    #|        "400":
    #|          description: bad
    #|          content:
    #|            application/json:
    #|              schema: { $ref: "#/components/schemas/ExtPatch" }
    #|        "404":
    #|          description: missing
    #|  /ping-a:
    #|    post:
    #|      operationId: pingA
    #|      tags: [Headers]
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema: { $ref: "#/components/schemas/EmptyRec" }
    #|      responses:
    #|        "204":
    #|          description: no content
    #|          headers:
    #|            X-Request-Id:
    #|              required: true
    #|              schema: { type: string }
    #|  /ping-b:
    #|    post:
    #|      operationId: pingB
    #|      tags: [Headers]
    #|      responses:
    #|        "204":
    #|          description: no content
    #|          headers:
    #|            X-Request-Id:
    #|              required: true
    #|              schema: { type: string }
    #|  /stream:
    #|    get:
    #|      operationId: streamEvents
    #|      tags: [Streaming]
    #|      responses:
    #|        "200":
    #|          description: sse
    #|          headers:
    #|            X-Stream-Id:
    #|              required: true
    #|              schema: { type: string }
    #|            X-Opt-Int:
    #|              required: false
    #|              schema: { type: integer }
    #|          content:
    #|            text/event-stream:
    #|              schema: { type: string }
    #|        "204":
    #|          description: empty
    #|  /ws:
    #|    get:
    #|      operationId: connectWs
    #|      tags: [Ws]
    #|      parameters:
    #|        - name: Sec-WebSocket-Protocol
    #|          in: header
    #|          required: false
    #|          schema: { type: string }
    #|      responses:
    #|        "101":
    #|          description: ws
  @fs.write_string_to_file(spec_path, spec_yaml)

  let (g1, gl1) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_default, "--module", "acme/w73_default",
    "--emit-validators", "--emit-typed-errors", "--emit-tests", "--open-enums", "--open-unions",
    "--model-split-threshold", "2",
  ])
  if g1 != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("generate default failed: " + gl1.join("\n"))
  }

  let (g2, gl2) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_tristate, "--module", "acme/w73_tristate",
    "--tri-state", "--emit-validators", "--emit-typed-errors", "--emit-tests", "--closed-enums",
    "--closed-unions", "--model-split-threshold", "2",
  ])
  if g2 != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("generate tristate failed: " + gl2.join("\n"))
  }

  for dir in [out_default, out_tristate] {
    let (fmt_code, fmt_out, fmt_err) = exec_cmd(
      "moon",
      ["fmt", "--check"],
      cwd=dir,
    )
    if fmt_code != 0 {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail(
        "moon fmt --check failed in " +
        dir +
        ":\nstdout:\n" +
        fmt_out +
        "\nstderr:\n" +
        fmt_err,
      )
    }
  }

  @fs.write_string_to_file(
    work_dir + "/moon.work",
    "members = [\n  \"./openapi_client_runtime\",\n  \"./w73_default\",\n  \"./w73_tristate\",\n]\n",
  )
  let (ln1, _, ln1_err) = exec_cmd("ln", [
    "-s",
    repo_root + "/openapi_client_runtime",
    work_dir + "/openapi_client_runtime",
  ])
  if ln1 != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("ln runtime failed: " + ln1_err)
  }
  if @fs.path_exists(repo_root + "/.mooncakes") {
    let (ln2, _, ln2_err) = exec_cmd("ln", [
      "-s",
      repo_root + "/.mooncakes",
      work_dir + "/.mooncakes",
    ])
    if ln2 != 0 {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail("ln .mooncakes failed: " + ln2_err)
    }
  }

  let (chk_code, chk_out, chk_err) = exec_cmd(
    "moon",
    [
      "check", "--target", "all", "--warn-list", "+unnecessary_annotation", "--output-json",
    ],
    cwd=work_dir,
  )
  if chk_code != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail(
      "moon check --target all --warn-list +unnecessary_annotation failed:\nstdout:\n" +
      chk_out +
      "\nstderr:\n" +
      chk_err,
    )
  }
  let client_diags = collect_diagnostics_for_dirs(chk_out + "\n" + chk_err, [
    "/w73_default/", "/w73_tristate/",
  ])
  if !client_diags.is_empty() {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail(
      "expected zero diagnostics under +unnecessary_annotation in generated clients, got:\n" +
      client_diags.join("\n"),
    )
  }

  for pkg in ["w73_default/gentests", "w73_tristate/gentests"] {
    let (tst_code, tst_out, tst_err) = exec_cmd(
      "moon",
      ["test", "--target", "native", pkg],
      cwd=work_dir,
    )
    if tst_code != 0 {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail(
        "moon test failed for " +
        pkg +
        ":\nstdout:\n" +
        tst_out +
        "\nstderr:\n" +
        tst_err,
      )
    }
  }
  ignore(exec_cmd("rm", ["-rf", work_dir]))
}

///|
async test "bare moon test runs gentests on default wasm target for --emit-tests clients (issue #4)" {
  let (pwd_code, pwd_out, _) = exec_cmd("pwd", [])
  assert_eq(pwd_code, 0)
  let cwd = pwd_out.trim().to_owned()
  let repo_root = if @fs.path_exists(cwd + "/openapi_client_runtime/moon.mod") {
    cwd
  } else if @fs.path_exists(cwd + "/../openapi_client_runtime/moon.mod") {
    cwd + "/.."
  } else {
    fail("could not locate workspace root from " + cwd)
  }
  let work_dir = "/tmp/openapi_moonbit_issue4_e2e_test"
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  @cli.ensure_dir_recursive(work_dir)
  defer @async.protect_from_cancel(() => {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
  })

  let spec_path = work_dir + "/spec.yaml"
  let spec_yaml =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Issue 4 Test API
    #|  version: "1.0.0"
    #|paths:
    #|  /items/{id}:
    #|    get:
    #|      operationId: getItem
    #|      tags: [Items]
    #|      parameters:
    #|        - name: id
    #|          in: path
    #|          required: true
    #|          schema:
    #|            type: string
    #|            format: uuid
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: "#/components/schemas/Item"
    #|components:
    #|  schemas:
    #|    Item:
    #|      type: object
    #|      required: [id, createdAt]
    #|      properties:
    #|        id:
    #|          type: string
    #|          format: uuid
    #|          example: "550e8400-e29b-41d4-a716-446655440000"
    #|        createdAt:
    #|          type: string
    #|          format: date-time
    #|          example: "2026-01-01T00:00:00Z"
    #|        label:
    #|          type: string
    #|          example: "widget"
    #|      example:
    #|        id: "550e8400-e29b-41d4-a716-446655440000"
    #|        createdAt: "2026-01-01T00:00:00Z"
    #|        label: "widget"
  @fs.write_string_to_file(spec_path, spec_yaml)

  let sync_spec_path = work_dir + "/sync_spec.yaml"
  let sync_spec_yaml =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Sync Models API
    #|  version: "1.0.0"
    #|paths: {}
    #|components:
    #|  schemas:
    #|    Note:
    #|      type: object
    #|      required: [body]
    #|      properties:
    #|        body:
    #|          type: string
    #|          example: "Contact @client.admin, @ws.ops, @uuid.gen for async test "
    #|      example:
    #|        body: "Contact @client.admin, @ws.ops, @uuid.gen for async test "
  @fs.write_string_to_file(sync_spec_path, sync_spec_yaml)

  let out_async = work_dir + "/issue4_async"
  let out_sync = work_dir + "/issue4_sync"
  let (g1, gl1) = @cli.run_with_args([
    "generate", "--spec", spec_path, "--out", out_async, "--module", "acme/issue4_async",
    "--emit-tests",
  ])
  if g1 != 0 {
    fail("generate issue4_async failed: " + gl1.join("\n"))
  }
  let g1_text = gl1.join("\n")
  assert_true(g1_text.contains("moon test"))
  assert_true(g1_text.contains("--target native"))

  let (g2, gl2) = @cli.run_with_args([
    "generate", "--spec", sync_spec_path, "--out", out_sync, "--module", "acme/issue4_sync",
    "--emit-tests",
  ])
  if g2 != 0 {
    fail("generate issue4_sync failed: " + gl2.join("\n"))
  }
  assert_true(
    gl2.join("\n").contains("all targets supported: wasm, wasm-gc, native, js"),
  )

  // Verify zero drift under `check` and canonical `moon fmt --check`
  let (ck1, ckl1) = @cli.run_with_args([
    "check", "--spec", spec_path, "--out", out_async, "--module", "acme/issue4_async",
    "--emit-tests",
  ])
  if ck1 != 0 {
    fail("check issue4_async failed: " + ckl1.join("\n"))
  }
  let (ck2, ckl2) = @cli.run_with_args([
    "check", "--spec", sync_spec_path, "--out", out_sync, "--module", "acme/issue4_sync",
    "--emit-tests",
  ])
  if ck2 != 0 {
    fail("check issue4_sync failed: " + ckl2.join("\n"))
  }

  @fs.write_string_to_file(
    work_dir + "/moon.work",
    "members = [\n  \"./openapi_client_runtime\",\n  \"./issue4_async\",\n  \"./issue4_sync\",\n]\n",
  )
  let (ln1, _, ln1_err) = exec_cmd("ln", [
    "-s",
    repo_root + "/openapi_client_runtime",
    work_dir + "/openapi_client_runtime",
  ])
  if ln1 != 0 {
    ignore(exec_cmd("rm", ["-rf", work_dir]))
    fail("ln runtime failed: " + ln1_err)
  }
  if @fs.path_exists(repo_root + "/.mooncakes") {
    let (ln2, _, ln2_err) = exec_cmd("ln", [
      "-s",
      repo_root + "/.mooncakes",
      work_dir + "/.mooncakes",
    ])
    if ln2 != 0 {
      ignore(exec_cmd("rm", ["-rf", work_dir]))
      fail("ln .mooncakes failed: " + ln2_err)
    }
  }

  // 1. Canonical formatting check and type-check across all targets with --deny-warn
  let (fmt_code, fmt_out, fmt_err) = exec_cmd(
    "moon",
    ["fmt", "--check"],
    cwd=work_dir,
  )
  if fmt_code != 0 {
    fail(
      "moon fmt --check failed:\nstdout:\n" + fmt_out + "\nstderr:\n" + fmt_err,
    )
  }
  let (chk_code, chk_out, chk_err) = exec_cmd(
    "moon",
    ["check", "--target", "all", "--deny-warn"],
    cwd=work_dir,
  )
  if chk_code != 0 {
    fail(
      "moon check --target all failed:\nstdout:\n" +
      chk_out +
      "\nstderr:\n" +
      chk_err,
    )
  }

  // 2. Bare `moon test` (no `--target`) must execute gentests on the default wasm target
  let (bare_code, bare_out, bare_err) = exec_cmd(
    "moon",
    ["test", "issue4_async/gentests"],
    cwd=work_dir,
  )
  let bare_combined = bare_out + "\n" + bare_err
  if bare_code != 0 ||
    bare_combined.contains("Total tests: 0") ||
    bare_combined.contains("no test entry found") ||
    !bare_combined.contains("Total tests: 2, passed: 2, failed: 0") {
    fail(
      "bare `moon test` on issue4_async/gentests did not execute gentests:\nstdout:\n" +
      bare_out +
      "\nstderr:\n" +
      bare_err,
    )
  }

  // Also verify bare `moon test --verbose` invoked inside the generated module directory
  let (dir_code, dir_out, dir_err) = exec_cmd(
    "moon",
    ["test", "--verbose"],
    cwd=out_async,
  )
  let dir_combined = dir_out + "\n" + dir_err
  if dir_code != 0 ||
    !dir_combined.contains(
      "[acme/issue4_async] test gentests/examples_test.mbt",
    ) ||
    !dir_combined.contains(
      "[acme/issue4_async] test gentests/operations_test.mbt",
    ) {
    fail(
      "bare `moon test --verbose` in issue4_async did not execute gentests:\nstdout:\n" +
      dir_out +
      "\nstderr:\n" +
      dir_err,
    )
  }

  // 3. Explicit `--target native` executes gentests and `--target js --build-only` compiles
  let (nat_code, nat_out, nat_err) = exec_cmd(
    "moon",
    ["test", "--target", "native", "issue4_async/gentests"],
    cwd=work_dir,
  )
  let nat_combined = nat_out + "\n" + nat_err
  if nat_code != 0 ||
    !nat_combined.contains("Total tests: 2, passed: 2, failed: 0") {
    fail(
      "`moon test --target native` in issue4_async failed:\nstdout:\n" +
      nat_out +
      "\nstderr:\n" +
      nat_err,
    )
  }
  let (js_code, js_out, js_err) = exec_cmd(
    "moon",
    ["test", "--target", "js", "--build-only", "issue4_async/gentests"],
    cwd=work_dir,
  )
  if js_code != 0 {
    fail(
      "`moon test --target js --build-only` in issue4_async failed:\nstdout:\n" +
      js_out +
      "\nstderr:\n" +
      js_err,
    )
  }

  // 4. Sync-only client runs bare `moon test` AND `--target wasm-gc`
  for
    cmd_args in [
      ["test", "issue4_sync/gentests"],
      ["test", "--target", "wasm-gc", "issue4_sync/gentests"],
    ] {
    let (sc, sout, serr) = exec_cmd("moon", cmd_args, cwd=work_dir)
    let combined = sout + "\n" + serr
    if sc != 0 || !combined.contains("Total tests: 1, passed: 1, failed: 0") {
      fail(
        "sync-only client test failed for args " +
        cmd_args.join(" ") +
        ":\nstdout:\n" +
        sout +
        "\nstderr:\n" +
        serr,
      )
    }
  }
}
