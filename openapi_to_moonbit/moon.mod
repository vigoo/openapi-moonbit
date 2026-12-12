// General-purpose OpenAPI -> MoonBit client generator. Parses OpenAPI 3.x
// YAML/JSON, builds a semantic IR and emits MoonBit client packages through
// vigoo/moonbit_codegen.
name = "vigoo/openapi_to_moonbit"

version = "0.1.1"

readme = "README.mbt.md"

repository = "https://github.com/vigoo/openapi-moonbit"

license = "Apache-2.0"

keywords = [ "openapi", "codegen", "moonbit", "http", "client", "cli" ]

description = "General-purpose OpenAPI 3.0 & 3.1 to MoonBit HTTP, streaming, and WebSocket client generator (sans-IO library + native CLI)."

preferred_target = "native"

import {
  "bobzhang/yaml@0.1.3",
  "moonbitlang/x@0.5.9",
  "vigoo/moonbit_codegen@0.1.1",
}
