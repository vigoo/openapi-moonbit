// Contract for `vigoo/openapi_to_moonbit/cli` (plan 5.8).

///|
declare pub fn build_command() -> @argparse.Command

///|
declare pub fn usage_text() -> String

///|
declare pub fn parse_args(args : Array[String]) -> CliArgs raise CliError

///|
declare pub fn apply_cli_overrides(
  base : @config.GeneratorConfig,
  args : CliArgs,
) -> @config.GeneratorConfig

///|
declare pub fn join_path(dir : String, rel : String) -> String

///|
declare pub fn ensure_dir_recursive(path : String) -> Unit raise @fs.IOError

///|
declare pub fn parse_manifest(text : String) -> Array[String]

///|
declare pub fn write_generated_project(
  out_dir : String,
  project : @gen.GeneratedProject,
) -> WriteSummary raise @fs.IOError

///|
declare pub fn check_generated_project(
  out_dir : String,
  project : @gen.GeneratedProject,
) -> Array[String] raise @fs.IOError

///|
declare pub async fn format_project_with_moonfmt(
  project : @gen.GeneratedProject,
) -> @gen.GeneratedProject

///|
declare pub async fn run_cli(
  args_list : Array[String],
) -> (Int32, Array[String], Array[String])

///|
declare pub async fn run_with_args(
  args_list : Array[String],
) -> (Int32, Array[String])
