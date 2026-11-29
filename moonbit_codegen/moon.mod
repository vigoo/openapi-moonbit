// Reusable MoonBit code-generation library: naming, backend-neutral doc model,
// AST builders over moonbitlang/parser, rendering/formatting, and manifest
// (moon.mod / moon.pkg / moon.work) emission.
name = "vigoo/moonbit_codegen"

version = "0.1.0"

readme = "README.mbt.md"

repository = "https://github.com/vigoo/openapi-moonbit"

license = "Apache-2.0"

keywords = [ "codegen", "moonbit", "ast", "formatter" ]

description = "Reusable MoonBit code-generation library: naming, a backend-neutral source model, AST building, formatting and manifest emission."

preferred_target = "native"

import {
  "moonbitlang/parser@0.4.9",
  "moonbitlang/lexer@0.4.5",
  "moonbitlang/moon_config@0.4.6",
  "moonbitlang/x@0.5.9",
}
