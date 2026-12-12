// CLI argument parsing via `moonbitlang/core/argparse` and config overrides (plan 5.7, 5.8).

///|
/// Parsed `openapi-moonbit` CLI subcommand.
#derive(Debug, Eq)
pub(all) enum Subcommand {
  /// Generate a MoonBit client module on disk.
  Generate
  /// Regenerate in memory and fail if the output directory has drifted.
  Check
  /// Print an OpenAPI construct coverage report.
  Inspect
  /// Compare two OpenAPI specs and report breaking vs non-breaking changes.
  Diff
  /// Display rendered help text and exit `0`.
  Help(String)
  /// Display CLI version text and exit `0`.
  Version(String)
}

///|
/// CLI argument validation, I/O, or execution failure.
#derive(Debug, Eq)
pub(all) suberror CliError {
  CliError(String)
}

///|
/// Fully parsed CLI invocation options for `run_cli`.
#derive(Debug, Eq)
pub(all) struct CliArgs {
  subcommand : Subcommand
  spec_path : String
  spec_paths : Array[String]
  overlay_paths : Array[String]
  diff_old_path : String
  diff_new_path : String
  diff_json : Bool
  diff_fail_on_breaking : Bool
  out_dir : String
  config_path : String?
  module_name : String?
  module_version : String?
  client_name : String?
  error_name : String?
  open_string_enums : Bool?
  open_tagged_unions : Bool?
  tri_state : Bool?
  ignored_paths : Array[String]
  global_tags : Array[String]
  format_overrides : Map[String, String]
  type_renames : Map[String, String]
  operation_renames : Map[String, String]
  model_split_threshold : Int32?
  emit_tests : Bool?
  emit_validators : Bool?
  emit_typed_errors : Bool?
  format : Bool
  lenient : Bool
}

///|
fn shared_options(require_out : Bool) -> Array[@argparse.OptionArg] {
  let opts : Array[@argparse.OptionArg] = [
    @argparse.OptionArg(
      "spec",
      short='s',
      action=@argparse.Append,
      required=true,
      about="Path to OpenAPI 3.0/3.1 YAML/JSON specification (repeatable to merge)",
    ),
    @argparse.OptionArg(
      "overlay",
      action=@argparse.Append,
      about="Path to OpenAPI Overlay 1.0 YAML/JSON file to apply (repeatable)",
    ),
  ]
  if require_out {
    opts.push(
      @argparse.OptionArg(
        "out",
        short='o',
        required=true,
        about="Output MoonBit module directory",
      ),
    )
  }
  opts.push(
    @argparse.OptionArg(
      "config",
      short='c',
      about="Path to YAML generator config file",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "module",
      about="Override generated MoonBit module name",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "module-version",
      long="version",
      about="Override generated MoonBit module version",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "client-name",
      about="Override generated client struct name",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "error-name",
      about="Override generated client error suberror name",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "ignore-path",
      action=@argparse.Append,
      about="Exclude path or prefix* (repeatable)",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "global-tag",
      action=@argparse.Append,
      about="Mark tag as global/umbrella (repeatable)",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "format-override",
      action=@argparse.Append,
      about="Map OpenAPI format to MoonBit type as FMT=TYPE (repeatable)",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "type-rename",
      action=@argparse.Append,
      about="Rename generated model type as OLD=NEW (repeatable)",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "op-rename",
      action=@argparse.Append,
      about="Rename generated client method as OPID=METHOD (repeatable)",
    ),
  )
  opts.push(
    @argparse.OptionArg(
      "model-split-threshold",
      about="Split model files when schema count exceeds N (0 = single file)",
    ),
  )
  opts
}

///|
fn shared_flags() -> Array[@argparse.FlagArg] {
  [
    @argparse.FlagArg(
      "open-enums",
      negatable=true,
      conflicts_with=["closed-enums"],
      about="Add Unknown(String) fallback variant to string enums",
    ),
    @argparse.FlagArg(
      "closed-enums",
      conflicts_with=["open-enums"],
      about="Disable Unknown(String) fallback on string enums",
    ),
    @argparse.FlagArg(
      "open-unions",
      negatable=true,
      conflicts_with=["closed-unions"],
      about="Add Unknown(Json) fallback variant to tagged unions",
    ),
    @argparse.FlagArg(
      "closed-unions",
      conflicts_with=["open-unions"],
      about="Disable Unknown(Json) fallback on tagged unions",
    ),
    @argparse.FlagArg(
      "tri-state",
      negatable=true,
      about="Use NullableField[T] for optional+nullable fields",
    ),
    @argparse.FlagArg(
      "emit-tests",
      negatable=true,
      about="Emit generated gentests/ package with example and mock-transport tests",
    ),
    @argparse.FlagArg(
      "emit-validators",
      negatable=true,
      about="Emit validate(self) methods on model structs from OpenAPI validation keywords",
    ),
    @argparse.FlagArg(
      "emit-typed-errors",
      negatable=true,
      about="Emit typed <Op>Error decode helpers for 4xx/5xx/default responses",
    ),
    @argparse.FlagArg(
      "format",
      negatable=true,
      about="Format emitted MoonBit files through moonfmt (default: true; pass --no-format to disable)",
    ),
    @argparse.FlagArg("lenient", about="Continue despite spec/IR diagnostics"),
  ]
}

///|
/// Build the declarative `@argparse.Command` tree for `openapi-moonbit`.
pub fn build_command() -> @argparse.Command {
  @argparse.Command(
    "openapi-moonbit",
    about="Generate MoonBit HTTP clients from OpenAPI 3.0/3.1 specifications",
    version="0.1.1",
    arg_required_else_help=true,
    subcommand_required=true,
    subcommands=[
      @argparse.Command(
        "generate",
        about="Generate a MoonBit client module from an OpenAPI 3.0/3.1 spec",
        disable_version_flag=true,
        options=shared_options(true),
        flags=shared_flags(),
      ),
      @argparse.Command(
        "check",
        about="Regenerate in memory and diff against an existing output directory",
        disable_version_flag=true,
        options=shared_options(true),
        flags=shared_flags(),
      ),
      @argparse.Command(
        "inspect",
        about="Print a construct coverage report for an OpenAPI 3.0/3.1 spec",
        disable_version_flag=true,
        options=shared_options(false),
        flags=shared_flags(),
      ),
      @argparse.Command(
        "diff",
        about="Compare two OpenAPI specs and report breaking vs non-breaking API changes",
        disable_version_flag=true,
        options=[
          @argparse.OptionArg(
            "old",
            required=true,
            about="Path to baseline (old) OpenAPI YAML/JSON spec",
          ),
          @argparse.OptionArg(
            "new",
            required=true,
            about="Path to candidate (new) OpenAPI YAML/JSON spec",
          ),
          @argparse.OptionArg(
            "config",
            short='c',
            about="Path to YAML generator config file",
          ),
        ],
        flags=[
          @argparse.FlagArg("json", about="Render diff output as JSON"),
          @argparse.FlagArg(
            "fail-on-breaking",
            about="Exit with status 1 if any breaking changes are detected",
          ),
          @argparse.FlagArg(
            "open-enums",
            negatable=true,
            conflicts_with=["closed-enums"],
            about="Treat string enums as open when classifying added variants",
          ),
          @argparse.FlagArg(
            "closed-enums",
            conflicts_with=["open-enums"],
            about="Treat string enums as closed when classifying added variants",
          ),
          @argparse.FlagArg(
            "open-unions",
            negatable=true,
            conflicts_with=["closed-unions"],
            about="Treat tagged unions as open when classifying added variants",
          ),
          @argparse.FlagArg(
            "closed-unions",
            conflicts_with=["open-unions"],
            about="Treat tagged unions as closed when classifying added variants",
          ),
          @argparse.FlagArg(
            "lenient",
            about="Continue despite spec/IR diagnostics",
          ),
        ],
      ),
    ],
  )
}

///|
pub fn usage_text() -> String {
  build_command().render_help()
}

///|
fn parse_kv(raw : String, flag : String) -> (String, String) raise CliError {
  match raw.find("=") {
    Some(idx) if idx > 0 && idx + 1 < raw.length() => {
      let k = raw[:idx].to_owned().trim().to_owned()
      let v = raw[idx + 1:].to_owned().trim().to_owned()
      if k.is_empty() || v.is_empty() {
        raise CliError(
          "flag `\{flag}` expects non-empty `KEY=VALUE`, got `\{raw}`",
        )
      }
      (k, v)
    }
    _ => raise CliError("flag `\{flag}` expects `KEY=VALUE`, got `\{raw}`")
  }
}

///|
fn parse_non_neg_int32(raw : String, flag : String) -> Int32 raise CliError {
  if raw.is_empty() {
    raise CliError("flag `\{flag}` expects a non-negative integer")
  }
  let mut acc : Int32 = 0
  for ch in raw {
    if ch < '0' || ch > '9' {
      raise CliError(
        "flag `\{flag}` expects a non-negative integer, got `\{raw}`",
      )
    }
    let digit = ch.to_int() - '0'.to_int()
    if acc > (2147483647 - digit) / 10 {
      raise CliError("flag `\{flag}` integer overflow: `\{raw}`")
    }
    acc = acc * 10 + digit
  }
  acc
}

///|
fn empty_cli_args(subcommand : Subcommand) -> CliArgs {
  {
    subcommand,
    spec_path: "",
    spec_paths: [],
    overlay_paths: [],
    diff_old_path: "",
    diff_new_path: "",
    diff_json: false,
    diff_fail_on_breaking: false,
    out_dir: "",
    config_path: None,
    module_name: None,
    module_version: None,
    client_name: None,
    error_name: None,
    open_string_enums: None,
    open_tagged_unions: None,
    tri_state: None,
    ignored_paths: [],
    global_tags: [],
    format_overrides: Map([]),
    type_renames: Map([]),
    operation_renames: Map([]),
    model_split_threshold: None,
    emit_tests: None,
    emit_validators: None,
    emit_typed_errors: None,
    format: true,
    lenient: false,
  }
}

///|
fn opt_single(matches : @argparse.Matches, name : String) -> String? {
  match matches.values.get(name) {
    Some([.., last]) => Some(last)
    _ => None
  }
}

///|
fn opt_non_empty(
  matches : @argparse.Matches,
  name : String,
  flag : String,
) -> String? raise CliError {
  match opt_single(matches, name) {
    Some(s) if s.trim().is_empty() =>
      raise CliError("flag `\{flag}` must not be empty")
    other => other
  }
}

///|
fn opt_many(matches : @argparse.Matches, name : String) -> Array[String] {
  match matches.values.get(name) {
    Some(vals) => vals.copy()
    None => []
  }
}

///|
fn resolve_open_flag(
  matches : @argparse.Matches,
  open_name : String,
  closed_name : String,
) -> Bool? {
  match matches.flags.get(open_name) {
    Some(v) => Some(v)
    None =>
      match matches.flags.get(closed_name) {
        Some(true) => Some(false)
        _ => None
      }
  }
}

///|
pub fn parse_args(args : Array[String]) -> CliArgs raise CliError {
  let cmd = build_command()
  match cmd.parse_outcome(argv=args[:], env=Map([])) {
    @argparse.Help(text) => empty_cli_args(Help(text))
    @argparse.Version(text) => empty_cli_args(Version(text))
    @argparse.Failed(err) => raise CliError(err.to_string())
    @argparse.Parsed(top) => {
      let (sub_name, sub_matches) = match top.subcommand {
        Some(pair) => pair
        None => return empty_cli_args(Help(cmd.render_help()))
      }
      let subcommand : Subcommand = match sub_name {
        "generate" => Generate
        "check" => Check
        "inspect" => Inspect
        "diff" => Diff
        other => raise CliError("unknown subcommand `\{other}`")
      }
      if subcommand is Diff {
        let old_p = match opt_non_empty(sub_matches, "old", "--old") {
          Some(s) => s
          None => raise CliError("missing required option `--old <path>`")
        }
        let new_p = match opt_non_empty(sub_matches, "new", "--new") {
          Some(s) => s
          None => raise CliError("missing required option `--new <path>`")
        }
        return {
          ..empty_cli_args(Diff),
          diff_old_path: old_p,
          diff_new_path: new_p,
          diff_json: sub_matches.flags.get("json").unwrap_or(false),
          diff_fail_on_breaking: sub_matches.flags
          .get("fail-on-breaking")
          .unwrap_or(false),
          config_path: opt_non_empty(sub_matches, "config", "--config"),
          open_string_enums: resolve_open_flag(
            sub_matches, "open-enums", "closed-enums",
          ),
          open_tagged_unions: resolve_open_flag(
            sub_matches, "open-unions", "closed-unions",
          ),
          lenient: sub_matches.flags.get("lenient").unwrap_or(false),
        }
      }
      let spec_paths = opt_many(sub_matches, "spec")
      let spec_path = match spec_paths {
        [first, ..] if !first.is_empty() => first
        _ => raise CliError("missing required option `--spec <path>`")
      }
      for p in spec_paths {
        if p.trim().is_empty() {
          raise CliError("flag `--spec` must not be empty")
        }
      }
      let overlay_paths = opt_many(sub_matches, "overlay")
      for p in overlay_paths {
        if p.trim().is_empty() {
          raise CliError("flag `--overlay` must not be empty")
        }
      }
      let out_dir = match subcommand {
        Generate | Check =>
          match opt_non_empty(sub_matches, "out", "--out") {
            Some(o) => o
            None => raise CliError("missing required option `--out <dir>`")
          }
        Inspect | Diff | Help(_) | Version(_) => ""
      }
      let format_overrides : Map[String, String] = Map([])
      for raw in opt_many(sub_matches, "format-override") {
        let (k, v) = parse_kv(raw, "--format-override")
        format_overrides[k] = v
      }
      let type_renames : Map[String, String] = Map([])
      for raw in opt_many(sub_matches, "type-rename") {
        let (k, v) = parse_kv(raw, "--type-rename")
        type_renames[k] = v
      }
      let operation_renames : Map[String, String] = Map([])
      for raw in opt_many(sub_matches, "op-rename") {
        let (k, v) = parse_kv(raw, "--op-rename")
        operation_renames[k] = v
      }
      let model_split_threshold = match
        opt_single(sub_matches, "model-split-threshold") {
        Some(raw) => Some(parse_non_neg_int32(raw, "--model-split-threshold"))
        None => None
      }
      {
        subcommand,
        spec_path,
        spec_paths,
        overlay_paths,
        diff_old_path: "",
        diff_new_path: "",
        diff_json: false,
        diff_fail_on_breaking: false,
        out_dir,
        config_path: opt_non_empty(sub_matches, "config", "--config"),
        module_name: opt_non_empty(sub_matches, "module", "--module"),
        module_version: opt_non_empty(
          sub_matches, "module-version", "--version",
        ),
        client_name: opt_non_empty(sub_matches, "client-name", "--client-name"),
        error_name: opt_non_empty(sub_matches, "error-name", "--error-name"),
        open_string_enums: resolve_open_flag(
          sub_matches, "open-enums", "closed-enums",
        ),
        open_tagged_unions: resolve_open_flag(
          sub_matches, "open-unions", "closed-unions",
        ),
        tri_state: sub_matches.flags.get("tri-state"),
        ignored_paths: opt_many(sub_matches, "ignore-path"),
        global_tags: opt_many(sub_matches, "global-tag"),
        format_overrides,
        type_renames,
        operation_renames,
        model_split_threshold,
        emit_tests: sub_matches.flags.get("emit-tests"),
        emit_validators: sub_matches.flags.get("emit-validators"),
        emit_typed_errors: sub_matches.flags.get("emit-typed-errors"),
        format: sub_matches.flags.get("format").unwrap_or(true),
        lenient: sub_matches.flags.get("lenient").unwrap_or(false),
      }
    }
  }
}

///|
pub fn apply_cli_overrides(
  base : @config.GeneratorConfig,
  args : CliArgs,
) -> @config.GeneratorConfig {
  let ignored = base.ignored_paths.copy()
  for p in args.ignored_paths {
    ignored.push(p)
  }
  let gtags = base.global_tags.copy()
  for t in args.global_tags {
    gtags.push(t)
  }
  let fmts : Map[String, String] = Map([])
  for k, v in base.format_overrides {
    fmts[k] = v
  }
  for k, v in args.format_overrides {
    fmts[k] = v
  }
  let trenames : Map[String, String] = Map([])
  for k, v in base.type_renames {
    trenames[k] = v
  }
  for k, v in args.type_renames {
    trenames[k] = v
  }
  let orenames : Map[String, String] = Map([])
  for k, v in base.operation_renames {
    orenames[k] = v
  }
  for k, v in args.operation_renames {
    orenames[k] = v
  }
  {
    ..base,
    module_name: args.module_name.unwrap_or(base.module_name),
    module_version: args.module_version.unwrap_or(base.module_version),
    client_name: args.client_name.unwrap_or(base.client_name),
    error_name: args.error_name.unwrap_or(base.error_name),
    open_string_enums: args.open_string_enums.unwrap_or(base.open_string_enums),
    open_tagged_unions: args.open_tagged_unions.unwrap_or(
      base.open_tagged_unions,
    ),
    tri_state: args.tri_state.unwrap_or(base.tri_state),
    ignored_paths: ignored,
    global_tags: gtags,
    format_overrides: fmts,
    type_renames: trenames,
    operation_renames: orenames,
    model_split_threshold: args.model_split_threshold.unwrap_or(
      base.model_split_threshold,
    ),
    emit_tests: args.emit_tests.unwrap_or(base.emit_tests),
    emit_validators: args.emit_validators.unwrap_or(base.emit_validators),
    emit_typed_errors: args.emit_typed_errors.unwrap_or(base.emit_typed_errors),
  }
}
