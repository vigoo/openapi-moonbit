# Agent Guide — `openapi-moonbit`

MoonBit workspace housing the general-purpose OpenAPI 3.0/3.1 → MoonBit client
generator (`vigoo/openapi_to_moonbit`), its sans-IO client runtime
(`vigoo/openapi_client_runtime`), and the reusable code-generation library
(`vigoo/moonbit_codegen`).

## Hard Rules

- Manifests are plain-text `moon.mod` / `moon.pkg` / `moon.work`. **Never create `moon.mod.json` / `moon.pkg.json`.**
- Workspace siblings must be imported with an exact version (`"vigoo/moonbit_codegen@0.1.0"`); `moon.work` resolves them locally.
- Derives go **before** the type: `#derive(Debug, Eq)`. Trailing `derive(...)` is deprecated.
- No `try?`; use `try Ok(expr) catch { e => Err(e) }`.
- Use `Int32`/`UInt32` (not `Int`/`UInt`) and `Byte` for uint8.
- Prefer `Debug` + `debug_inspect` over deprecated `Show`.
- `async fn` raises `Error` by default unless `noraise` or typed `raise ...` is specified; there is no `await`.
- Trait impls use `impl Trait for X with fn method(...)`; expose trait methods for dot syntax via `extend X with Trait::{method}`.
- Keep `pkg.generated.mbti` files committed; regenerate with `moon check --target all` and review diffs as the public-API contract.

## Commands

```sh
moon check --target all --deny-warn
moon fmt && moon fmt --check
moon test --target native
moon test --target js
moon test --target wasm
moon test --target wasm-gc
./scripts/golden_check.sh
```
