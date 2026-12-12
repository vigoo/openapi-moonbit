# Changelog

All notable changes to `vigoo/moonbit_codegen`, `vigoo/openapi_client_runtime`, and `vigoo/openapi_to_moonbit` will be documented in this file.

## [0.1.1] - 2026-12-12

### `vigoo/moonbit_codegen@0.1.1`
- Version bump aligned with workspace release.

### `vigoo/openapi_client_runtime@0.1.1`
- Implemented `Show` for `TransportError` and `ws.WsError` (#6).

### `vigoo/openapi_to_moonbit@0.1.1`
- Supported externally-tagged single-key `oneOf`/`anyOf` enum schemas (e.g. Rust serde / Golem 1.6 style unions) with strongly-typed MoonBit enums and structural `FromJson`/`ToJson` codecs (#5).
- Implemented `Show` for generated `ApiError` suberrors (#6).
- Eliminated `Warning [0073]` (`unnecessary_annotation`) in generated client, model, operation, and test code (#7).
- Enabled `wasm` alongside `native` and `js` in generated `gentests/moon.pkg` (`supported_targets = "native+js+wasm"`), documented test commands in generated `README.mbt.md`, and printed test commands from CLI `generate` output (#8).
- Updated default `runtime_package` dependency to `vigoo/openapi_client_runtime@0.1.1`.

## [0.1.0] - 2026-11-29

Initial public release of all three modules:

### `vigoo/moonbit_codegen@0.1.0`
- Identifier word-splitting, case conversion (`to_pascal`, `to_camel`, `to_snake`, `to_kebab`), MoonBit keyword escaping, and scoped `Namer` with prelude type reservation.
- Backend-neutral `doc` source model (`SourceFile`, `Item`, declarations, `TypeExpr`, `DocComment`, `Attribute`).
- AST lowering over `moonbitlang/parser`, canonical formatting via `@moonfmt.format` with `@lexer`-token-span arrow-comma repair, and `moon.mod` / `moon.pkg` / `moon.work` emission with `ImportSet` alias-collision detection.

### `vigoo/openapi_client_runtime@0.1.0`
- Sans-IO HTTP `Request`, `Response`, `Headers` (with redacted `Debug` for sensitive headers), `TransportError`, and `pub(open) trait Transport`.
- Composable `Middleware`, `MiddlewareTransport[T]`, `RetryPolicy`, `RetryMiddleware`, and `RetryTransport[T]` (supporting both buffered `Transport` and `StreamingTransport`, with exponential backoff, jitter, and `Retry-After` handling).
- Strict `JsonReader`, `ObjectBuilder`, lossless 64-bit integer codecs, Base64, and UTC-normalized `@rjson.DateTime` (`Eq`, `Compare`, `Debug`, `FromJson`, `ToJson`).
- RFC 6570 path template expansion (with dot-segment traversal protection), `QueryBuilder`, `FormUrlEncodedBuilder`, `MultipartBuilder`, and header/cookie serializers.
- Bounded `O(N)` HTTP streaming (`ByteStream`, `StreamingResponse`, `StreamingTransport`, `StreamingMiddleware`, `StreamingMiddlewareTransport[T]`, `BufferedStreamingTransport[T]`, WHATWG `SseStream`, strict UTF-8 `NdjsonStream[T]`, `BinaryStream`).
- OAuth 2.0 Authorization Code + PKCE (S256), Client Credentials, and Refresh Token flows.
- `WebSocketDialer` and `WsConn` traits with `ws/core_async` (native/wasm) and `ws/js_ws` (JS/browser/Node) adapters.
- Built-in HTTP transports: `transport/core_async`, `transport/js_fetch`, `transport/wasi_http` (P2), `transport/wasi_http_p3` (P3), plus `testing` (`MockTransport`, `MockWsDialer`, `MockWsConn`).

### `vigoo/openapi_to_moonbit@0.1.0`
- OpenAPI 3.0 & 3.1 YAML/JSON loader, deterministic multi-spec merger, OpenAPI Overlays 1.0 engine, and sans-IO external `$ref` bundler.
- Semantic IR with 4-state presence (`Required`, `RequiredNullable`, `Optional`, `OptionalNullable`, plus optional tri-state `NullableField[T]`), `allOf` composition, discriminated & untagged unions, OpenAPI 3.1 multi-type arrays, open/closed enums, direction-aware `readOnly`/`writeOnly` type splitting, `IrHooks`, and `diff_ir`.
- Ergonomic code generator emitting `Foo::new(req~, opt?)` constructors, `@rjson.DateTime` fields, fluent `Client::with_auth`/`with_base_url`, grouped `pub(open)` traits, size-sharded model files, RFC 7578 multipart, SSE/NDJSON/binary streaming, WebSocket `101` upgrades, opt-in validators (`--emit-validators`), typed error decoders (`--emit-typed-errors`), and generated `gentests/` suites (`--emit-tests`).
- Native CLI (`openapi-moonbit`) with `generate`, `check`, `inspect`, and `diff` subcommands, plus a pure sans-IO `Pipeline` library API across all 4 MoonBit targets.
