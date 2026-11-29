// Generator tests for Phase 7 Batch 1 (7.2 readOnly/writeOnly + validators,
// 7.4 server variables, 7.5 form-urlencoded/text/xml/default/typed errors/headers).

///|
test "7.2 readOnly/writeOnly splits request vs response types and emits validators" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: Users, version: 1.0.0 }
    #|paths:
    #|  /users:
    #|    post:
    #|      operationId: createUser
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/json:
    #|            schema:
    #|              $ref: '#/components/schemas/User'
    #|      responses:
    #|        '201':
    #|          description: created
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: '#/components/schemas/User'
    #|components:
    #|  schemas:
    #|    User:
    #|      type: object
    #|      required: [id, name, password]
    #|      properties:
    #|        id:
    #|          type: string
    #|          readOnly: true
    #|        name:
    #|          type: string
    #|          minLength: 2
    #|          maxLength: 50
    #|        age:
    #|          type: integer
    #|          minimum: 0
    #|          maximum: 150
    #|        password:
    #|          type: string
    #|          writeOnly: true
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  // Response type User omits writeOnly `password`
  match ir.def("User") {
    Some(@ir.Record(r)) => {
      let names = r.fields.map(f => f.name)
      assert_true(names.contains("id"))
      assert_true(names.contains("name"))
      assert_false(names.contains("password"))
    }
    _ => fail("expected Record User")
  }
  // Synthesized UserRequest omits readOnly `id`, keeps `password`
  match ir.def("UserRequest") {
    Some(@ir.Record(r)) => {
      let names = r.fields.map(f => f.name)
      assert_false(names.contains("id"))
      assert_true(names.contains("name"))
      assert_true(names.contains("password"))
    }
    _ => fail("expected Record UserRequest")
  }
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(),
    emit_validators: true,
  }
  let project = @gen.generate(yaml, ir, cfg)
  let models_src = find_file(project, "model/types.mbt")
  assert_true(models_src.contains("pub fn User::validate"))
  assert_true(models_src.contains("pub fn UserRequest::validate"))
  assert_true(models_src.contains("minLength: `2`"))
  assert_true(models_src.contains("maxLength: `50`"))
  assert_true(models_src.contains("min: `0`"))
  assert_true(models_src.contains("max: `150`"))
}

///|
test "7.4 servers with variables emit typed Server enum and default-expanded base_url" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: MultiEnv, version: 1.0.0 }
    #|servers:
    #|  - url: https://{env}.api.example.com:{port}/v1
    #|    description: Regional API
    #|    variables:
    #|      env:
    #|        default: prod
    #|        enum: [prod, staging]
    #|      port:
    #|        default: "443"
    #|paths:
    #|  /ping:
    #|    get:
    #|      operationId: ping
    #|      responses:
    #|        '200': { description: ok }
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  assert_eq(
    ir.servers()[0].default_url(),
    "https://prod.api.example.com:443/v1",
  )
  let project = @gen.generate(yaml, ir, @config.GeneratorConfig::default())
  let cfg_src = find_file(project, "config.mbt")
  assert_true(cfg_src.contains("https://prod.api.example.com:443/v1"))
  assert_true(cfg_src.contains("pub(all) enum Server"))
  assert_true(cfg_src.contains("pub fn Server::url"))
  assert_true(cfg_src.contains("pub fn Server::default"))
  assert_true(cfg_src.contains("Prod"))
  assert_true(cfg_src.contains("Staging"))
}

///|
test "7.5 form-urlencoded, text/xml, default-only response, typed errors, and array response header" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: Media, version: 1.0.0 }
    #|paths:
    #|  /token:
    #|    post:
    #|      operationId: postToken
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/x-www-form-urlencoded:
    #|            schema:
    #|              type: object
    #|              required: [grant_type]
    #|              properties:
    #|                grant_type: { type: string }
    #|                scope: { type: string }
    #|      responses:
    #|        '200':
    #|          description: ok
    #|          headers:
    #|            X-Scopes:
    #|              required: true
    #|              schema:
    #|                type: array
    #|                items: { type: string }
    #|          content:
    #|            application/json:
    #|              schema: { type: string }
    #|        '400':
    #|          description: bad request
    #|          content:
    #|            application/json:
    #|              schema:
    #|                $ref: '#/components/schemas/ErrDetail'
    #|        '5XX':
    #|          description: server error
    #|          content:
    #|            text/plain:
    #|              schema: { type: string }
    #|  /xml-echo:
    #|    post:
    #|      operationId: xmlEcho
    #|      requestBody:
    #|        required: true
    #|        content:
    #|          application/xml:
    #|            schema: { type: string }
    #|      responses:
    #|        default:
    #|          description: echoed xml
    #|          content:
    #|            application/xml:
    #|              schema: { type: string }
    #|components:
    #|  schemas:
    #|    ErrDetail:
    #|      type: object
    #|      required: [code]
    #|      properties:
    #|        code: { type: string }
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  let cfg : @config.GeneratorConfig = {
    ..@config.GeneratorConfig::default(),
    emit_typed_errors: true,
  }
  let project = @gen.generate(yaml, ir, cfg)
  let ops_src = find_file(project, "ops_core.mbt")
  assert_true(ops_src.contains("FormUrlEncodedBuilder::new()"))
  assert_true(ops_src.contains("application/xml"))
  assert_true(ops_src.contains("pub(all) enum PostTokenError"))
  assert_true(ops_src.contains("pub fn PostTokenError::from_api_error"))
  assert_true(ops_src.contains("400 =>"))
  assert_true(ops_src.contains("500..<600 =>"))
  assert_true(ops_src.contains(".split(\",\")"))
  // default-only response decodes as String on 200..<400
  assert_true(ops_src.contains("200..<400 => __resp.text()"))
}
