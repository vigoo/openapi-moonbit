# vigoo/openapi_to_moonbit

General-purpose OpenAPI 3.0 & 3.1 → MoonBit HTTP, streaming, and WebSocket client generator.

Emits clean, formatted, multi-backend MoonBit client packages backed by `vigoo/openapi_client_runtime` and `vigoo/moonbit_codegen`.

## Install

Add as a MoonBit library dependency (pure / sans-IO across `native`, `js`, `wasm`, and `wasm-gc`):

```sh
moon add vigoo/openapi_to_moonbit
```

Or run the native CLI directly from source:

```sh
moon run --target native openapi_to_moonbit/cmd/openapi_moonbit -- --help
```

## Packages

| Package | Targets | Purpose |
|---|---|---|
| `vigoo/openapi_to_moonbit` | `native`, `js`, `wasm`, `wasm-gc` | Top-level facade: `Pipeline`, `load_yaml`, `load_json`, `build_ir`, `diff_specs`, `diff_ir`, `generate`, `inspect_report`. |
| `vigoo/openapi_to_moonbit/spec` | `native`, `js`, `wasm`, `wasm-gc` | OpenAPI 3.0/3.1 YAML & JSON loader, multi-spec merger, OpenAPI Overlays 1.0 engine, and sans-IO external `$ref` bundler. |
| `vigoo/openapi_to_moonbit/ir` | `native`, `js`, `wasm`, `wasm-gc` | Semantic IR lowering (`allOf`, discriminated & untagged unions, 4-state presence, `readOnly`/`writeOnly` splitting, tag grouping), `IrHooks`, and `diff_ir`. |
| `vigoo/openapi_to_moonbit/config` | `native`, `js`, `wasm`, `wasm-gc` | YAML & programmatic `GeneratorConfig` with validation. |
| `vigoo/openapi_to_moonbit/gen` | `native`, `js`, `wasm`, `wasm-gc` | Deterministic MoonBit project emitter (models, client, grouped operation traits, optional `gentests/`, and manifest). |
| `vigoo/openapi_to_moonbit/cli` | `native` | CLI argument parser, jailed local external `$ref` loader, filesystem writer, and drift checker. |
| `vigoo/openapi_to_moonbit/cmd/openapi_moonbit` | `native` | Executable CLI entry point (`openapi-moonbit`). |

## Features

- **OpenAPI 3.0 & 3.1** YAML and JSON specs, multi-spec merging (`--spec` repeatable), OpenAPI Overlays 1.0 (`--overlay` repeatable), and local/custom external `$ref` bundling.
- **Rich Schema Lowering:** records with 4-state presence (`Required`, `RequiredNullable`, `Optional`, `OptionalNullable`, plus optional tri-state `NullableField[T]`), ergonomic `Foo::new(req~, opt?)` constructors, `oneOf`/`anyOf` discriminated & untagged unions, `allOf` inheritance/composition, OpenAPI 3.1 multi-type arrays, open/closed string enums, direction-aware `readOnly`/`writeOnly` request/response type splitting, and `@rjson.DateTime` (`Eq` + `Compare`).
- **Full Operation Support:** path/query/header/cookie parameter styles, JSON, binary, text, `application/x-www-form-urlencoded`, and RFC 7578 `multipart/form-data` (with optional filenames), response headers, multi-status result enums, opt-in typed `<Op>Error` decoders (`--emit-typed-errors`), opt-in `validate()` methods (`--emit-validators`), HTTP streaming (SSE / NDJSON / chunked binary), WebSocket `101` upgrades, and server variable enums.
- **Generated Test Suites:** `--emit-tests` generates a `gentests/` package with schema example codec round-trips and mock-transport operation tests.
- **API-Surface Diffing:** `diff` compares two specs and classifies `Breaking` vs `NonBreaking` changes (text or `--json`, with `--fail-on-breaking` for CI).

## CLI Usage

```sh
# Generate a client module
openapi-moonbit generate \
  --spec api.yaml \
  --config client-config.yaml \
  --out my_client

# Merge multiple specs and apply overlays
openapi-moonbit generate \
  --spec core.yaml --spec billing.yaml \
  --overlay fixups.overlay.yaml \
  --out my_client --module acme/my_client

# Verify generated files are up to date (CI drift check)
openapi-moonbit check --spec api.yaml --config client-config.yaml --out my_client

# Inspect schema and operation coverage
openapi-moonbit inspect --spec api.yaml

# Diff two specs for breaking API changes
openapi-moonbit diff --old v1.yaml --new v2.yaml --fail-on-breaking
```

### Common `generate` / `check` Flags

- `--spec <path>` (repeatable) — OpenAPI 3.0/3.1 YAML or JSON input
- `--overlay <path>` (repeatable) — OpenAPI Overlay 1.0 YAML or JSON patch
- `--config <path>` — YAML `GeneratorConfig` file
- `--out <dir>` — Output MoonBit module directory
- `--module <owner/name>`, `--version <ver>`, `--client-name <Name>`, `--error-name <Name>`
- `--open-enums` / `--closed-enums`, `--open-unions` / `--closed-unions`, `--tri-state`
- `--ignore-path <path_or_prefix*>`, `--global-tag <tag>`, `--format-override <FMT=TYPE>`
- `--type-rename <Old=New>`, `--op-rename <opId=method>`, `--model-split-threshold <N>`
- `--emit-tests`, `--emit-validators`, `--emit-typed-errors`, `--no-format`, `--lenient`

## YAML Configuration Reference

```yaml
module_name: acme/my_client
module_version: "0.1.0"
description: "Generated MoonBit client for Acme API."
repository: "https://github.com/acme/my-client-moonbit"
license: Apache-2.0
keywords:
  - acme
  - openapi
  - client
default_base_url: "https://api.acme.example"
runtime_package: "vigoo/openapi_client_runtime@0.1.1"
x_package: "moonbitlang/x@0.5.9"
client_name: Client
error_name: ApiError
open_string_enums: true
open_tagged_unions: true
tri_state: false
model_split_threshold: 40
emit_tests: true
emit_validators: false
emit_typed_errors: false
ignored_paths:
  - /internal/*
global_tags:
  - UmbrellaService
format_overrides:
  date-time: "@rjson.DateTime"
type_renames:
  LegacyDto: Item
operation_renames:
  getV1Items: list_items
```

## Programmatic Sans-IO Pipeline

The library facade (`vigoo/openapi_to_moonbit`) is pure/sans-IO and runs across `native`, `js`, `wasm`, and `wasm-gc`:

```mbt check
///|
test "programmatic pipeline generates a complete client project" {
  let spec_yaml =
    #|openapi: "3.0.3"
    #|info:
    #|  title: Pet API
    #|  version: "1.0.0"
    #|paths:
    #|  /pets:
    #|    get:
    #|      operationId: listPets
    #|      tags: [Pets]
    #|      responses:
    #|        "200":
    #|          description: ok
    #|          content:
    #|            application/json:
    #|              schema:
    #|                type: array
    #|                items:
    #|                  type: string
  let project = @openapi_to_moonbit.Pipeline::from_yaml(spec_yaml)
    .with_config(
      @config.GeneratorConfig::default(module_name="acme/pet_client"),
    )
    .generate()
  assert_true(project.files.iter().any(f => f.path == "ops_pets.mbt"))
  assert_true(project.files.iter().any(f => f.path == "client.mbt"))
}
```
