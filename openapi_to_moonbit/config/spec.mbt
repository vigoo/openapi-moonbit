// Contract for `vigoo/openapi_to_moonbit/config` (plan 5.7).

///|
declare pub fn GeneratorConfig::default(
  module_name? : String,
) -> GeneratorConfig

///|
declare pub fn GeneratorConfig::validate(
  self : GeneratorConfig,
) -> Unit raise ConfigError

///|
declare pub fn GeneratorConfig::from_yaml(
  text : String,
) -> GeneratorConfig raise ConfigError

///|
declare pub fn GeneratorConfig::to_ir_options(
  self : GeneratorConfig,
) -> @ir.IrOptions

///|
declare pub fn GeneratorConfig::is_path_ignored(
  self : GeneratorConfig,
  path : String,
) -> Bool

///|
declare pub fn GeneratorConfig::resolve_type_name(
  self : GeneratorConfig,
  name : String,
) -> String

///|
declare pub fn GeneratorConfig::resolve_operation_name(
  self : GeneratorConfig,
  operation_id : String,
  default_method : String,
) -> String

///|
declare pub fn GeneratorConfig::format_override(
  self : GeneratorConfig,
  format : String,
) -> String?
