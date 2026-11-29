// Generator tests for Phase 7 Batch 2: 7.3 (OAuth2 flows + Auth::Combined +
// spec-driven Auth constructors) and 7.7 (SSE, NDJSON, chunked binary streaming).

///|
test "7.3 OAuth2 flows decode cleanly and emit Auth::Combined + scheme constructors" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: SecureAPI, version: 1.0.0 }
    #|security:
    #|  - ApiKeyAuth: []
    #|    BasicAuth: []
    #|paths:
    #|  /secret:
    #|    get:
    #|      operationId: getSecret
    #|      responses:
    #|        '200': { description: ok }
    #|components:
    #|  securitySchemes:
    #|    ApiKeyAuth:
    #|      type: apiKey
    #|      in: header
    #|      name: X-Api-Key
    #|    BasicAuth:
    #|      type: http
    #|      scheme: basic
    #|    OAuthApp:
    #|      type: oauth2
    #|      flows:
    #|        authorizationCode:
    #|          authorizationUrl: https://auth.example.test/authorize
    #|          tokenUrl: https://auth.example.test/token
    #|          scopes:
    #|            read: Read access
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  assert_eq(ir.security_schemes().length(), 3)
  let project = @gen.generate(yaml, ir, @config.GeneratorConfig::default())
  let cfg_src = find_file(project, "config.mbt")
  let client_src = find_file(project, "client.mbt")
  assert_true(cfg_src.contains("Combined(Array[Auth])"))
  assert_true(cfg_src.contains("pub fn Auth::api_key_auth"))
  assert_true(cfg_src.contains("\"X-Api-Key\""))
  assert_true(cfg_src.contains("pub fn Auth::basic_auth"))
  assert_true(cfg_src.contains("pub fn Auth::o_auth_app"))
  assert_true(cfg_src.contains("https://auth.example.test/token"))
  assert_true(client_src.contains("apply_auth_query"))
  assert_true(client_src.contains("apply_auth_headers"))
}

///|
test "7.7 SSE, NDJSON, and chunked binary streaming emit StreamingTransport client & decoders" {
  let yaml =
    #|openapi: 3.0.3
    #|info: { title: StreamAPI, version: 1.0.0 }
    #|paths:
    #|  /events:
    #|    get:
    #|      operationId: subscribeEvents
    #|      responses:
    #|        '200':
    #|          description: SSE feed
    #|          content:
    #|            text/event-stream:
    #|              schema: { type: string }
    #|  /logs:
    #|    get:
    #|      operationId: streamLogs
    #|      responses:
    #|        '200':
    #|          description: NDJSON log entries
    #|          content:
    #|            application/x-ndjson:
    #|              schema:
    #|                $ref: '#/components/schemas/LogEntry'
    #|  /download:
    #|    get:
    #|      operationId: downloadStream
    #|      responses:
    #|        '200':
    #|          description: Chunked binary download
    #|          x-moonbit-stream: binary
    #|          content:
    #|            application/octet-stream:
    #|              schema: { type: string, format: binary }
    #|components:
    #|  schemas:
    #|    LogEntry:
    #|      type: object
    #|      required: [msg]
    #|      properties:
    #|        msg: { type: string }
  let loaded = @spec.load_yaml(yaml)
  let ir = @ir.build_ir(loaded)
  assert_false(ir.diags().has_errors())
  let project = @gen.generate(yaml, ir, @config.GeneratorConfig::default())
  let pkg_src = find_file(project, "moon.pkg")
  let client_src = find_file(project, "client.mbt")
  let ops_src = find_file(project, "ops_core.mbt")
  assert_true(pkg_src.contains("vigoo/openapi_client_runtime/stream"))
  assert_true(client_src.contains("stream_transport"))
  assert_true(client_src.contains("Client::new_streaming"))
  assert_true(ops_src.contains("@stream.SseStream"))
  assert_true(ops_src.contains("@stream.NdjsonStream[@model.LogEntry]"))
  assert_true(ops_src.contains("@stream.BinaryStream"))
  assert_true(client_src.contains("@stream.BufferedStreamingTransport::new"))
  assert_true(ops_src.contains("self.send_stream_request("))
}
