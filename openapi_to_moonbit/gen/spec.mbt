// Contract for `vigoo/openapi_to_moonbit/gen` (plan 5.1-5.6, 5.9).

///|
declare pub fn compute_spec_hash(raw_spec : String) -> String

///|
declare pub fn generate(
  raw_spec : String,
  ir : @ir.IrModel,
  cfg : @config.GeneratorConfig,
) -> GeneratedProject raise @doc.CodegenError

///|
declare pub fn generate_with_hooks(
  raw_spec : String,
  ir : @ir.IrModel,
  cfg : @config.GeneratorConfig,
  post_process? : (Array[GeneratedFile]) -> Array[GeneratedFile],
) -> GeneratedProject raise @doc.CodegenError

///|
declare pub fn inspect_report(
  ir : @ir.IrModel,
  cfg : @config.GeneratorConfig,
) -> String
