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

  // 2. Run the generated gentests/ suite on native
  let (tst_code, tst_out, tst_err) = exec_cmd(
    "moon",
    ["test", "--target", "native", "phase7_client/gentests"],
    cwd=work_dir,
  )
  ignore(exec_cmd("rm", ["-rf", work_dir]))
  if tst_code != 0 {
    fail(
      "moon test on generated Phase 7 client failed:\nstdout:\n" +
      tst_out +
      "\nstderr:\n" +
      tst_err,
    )
  }
}
