# openapi-moonbit

General-purpose OpenAPI 3.0 & 3.1 → MoonBit HTTP, streaming, and WebSocket client generator, backed by a sans-IO client runtime and a reusable MoonBit code-generation library.

## Architecture

```text
OpenAPI 3.0 / 3.1 (YAML / JSON + Overlays + external $refs)
        │
        ▼
vigoo/openapi_to_moonbit  ──▶  vigoo/moonbit_codegen
  (spec → ir → gen + CLI)        (name → doc → ast → fmt → project)
        │
        ▼
Generated MoonBit Client  ──▶  vigoo/openapi_client_runtime
  (e.g. vigoo/golem_client)      (Transport, Middleware/Retry, Streaming,
                                  WebSockets, OAuth2 PKCE, JSON/DateTime)
```

## Workspace Modules

| Module | Version | Targets | Purpose |
|---|---|---|---|
| [`vigoo/moonbit_codegen`](moonbit_codegen/README.mbt.md) | `0.1.0` | `native`, `js`, `wasm`, `wasm-gc` | Reusable MoonBit code-generation library: naming, backend-neutral doc model, AST builders, canonical formatting, and manifest (`moon.mod` / `moon.pkg` / `moon.work`) emission. |
| [`vigoo/openapi_client_runtime`](openapi_client_runtime/README.mbt.md) | `0.1.0` | `native`, `js`, `wasm`, `wasm-gc`* | Cross-target sans-IO runtime: `Transport`, `Middleware` / `RetryTransport`, `StreamingTransport` (SSE / NDJSON / binary), `WebSocketDialer`, `JsonReader` / `DateTime`, URL/query/form/multipart encoding, OAuth2 PKCE, and mock testing utilities. |
| [`vigoo/openapi_to_moonbit`](openapi_to_moonbit/README.mbt.md) | `0.1.0` | `native`, `js`, `wasm`, `wasm-gc` (CLI: `native`) | OpenAPI 3.0 & 3.1 → MoonBit client generator: YAML/JSON loader, multi-spec merging, OpenAPI Overlays 1.0, external `$ref` bundling, semantic IR, API-surface diffing, code generator, and CLI. |

\* Platform adapters target their respective backends: `transport/core_async` (`native`, `js`, `wasm`), `transport/js_fetch` & `ws/js_ws` (`js`), `ws/core_async` (`native`, `wasm`), and `transport/wasi_http` / `wasi_http_p3` (all targets).

See [`vigoo/golem-client-moonbit`](https://github.com/vigoo/golem-client-moonbit) for a production 194-operation / 754-model client generated with this toolchain.

## Quickstart

```sh
# Generate a MoonBit client module from an OpenAPI 3.0/3.1 spec
moon run --target native openapi_to_moonbit/cmd/openapi_moonbit -- \
  generate --spec api.yaml --out my_client --module acme/my_client

# Verify generated files are up to date (CI drift check)
moon run --target native openapi_to_moonbit/cmd/openapi_moonbit -- \
  check --spec api.yaml --out my_client --module acme/my_client

# Inspect schema & operation coverage
moon run --target native openapi_to_moonbit/cmd/openapi_moonbit -- \
  inspect --spec api.yaml

# Diff two OpenAPI specs for breaking vs non-breaking changes
moon run --target native openapi_to_moonbit/cmd/openapi_moonbit -- \
  diff --old v1.yaml --new v2.yaml --fail-on-breaking
```

Prebuilt `openapi-moonbit` native binaries for Linux, macOS, and Windows are attached to GitHub Releases.

## Development

```sh
moon check --target all --deny-warn
moon fmt && moon fmt --check
moon test --target native
moon test --target js
moon test --target wasm
moon test --target wasm-gc
./scripts/golden_check.sh
moon -C moonbit_codegen doc
moon -C openapi_client_runtime doc
moon -C openapi_to_moonbit doc
```

Requires the MoonBit toolchain (`moon`, `moonc`, `moonfmt`) on `PATH` — see <https://docs.moonbitlang.com>.

## License

Apache-2.0 — see [LICENSE](LICENSE).
