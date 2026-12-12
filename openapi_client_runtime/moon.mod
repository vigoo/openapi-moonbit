// Transport-agnostic runtime for generated OpenAPI clients: request/response
// model, Transport trait, JSON codecs for API-shaped data, URL/query/multipart
// encoding, WebSocket dialing and a mock transport for tests.
name = "vigoo/openapi_client_runtime"

version = "0.1.1"

readme = "README.mbt.md"

repository = "https://github.com/vigoo/openapi-moonbit"

license = "Apache-2.0"

keywords = [
  "http",
  "openapi",
  "transport",
  "streaming",
  "websocket",
  "oauth2",
  "client",
]

description = "Sans-IO runtime for generated OpenAPI clients: Transport, middleware & retries, SSE/NDJSON/binary streaming, WebSockets, OAuth2 PKCE, JSON codecs, and HTTP encodings."

import {
  "moonbitlang/x@0.5.9",
  "moonbitstack/moondate@0.2.1",
  "moonbitstack/moonmime@0.3.1",
  "moonbitstack/moonurl@0.3.1",
}
