// Runner for `openapi-moonbit` CLI commands (`generate`, `check`, `inspect`).

///|
fn load_config(args : CliArgs) -> @config.GeneratorConfig raise CliError {
  let base = match args.config_path {
    Some(path) => {
      let text = @fs.read_file_to_string(path) catch {
        @fs.IOError(msg) =>
          raise CliError("failed to read config `\{path}`: \{msg}")
      }
      @config.GeneratorConfig::from_yaml(text) catch {
        @config.InvalidYaml(msg) =>
          raise CliError("invalid YAML in config `\{path}`: \{msg}")
        @config.InvalidField(field~, message~) =>
          raise CliError("invalid config field `\{field}`: \{message}")
      }
    }
    None => @config.GeneratorConfig::default()
  }
  let merged = apply_cli_overrides(base, args)
  merged.validate() catch {
    @config.InvalidYaml(msg) => raise CliError("invalid config: \{msg}")
    @config.InvalidField(field~, message~) =>
      raise CliError("invalid config field `\{field}`: \{message}")
  }
  merged
}

///|
fn format_diag(d : @spec.Diagnostic) -> String {
  let sev = match d.severity {
    @spec.Error => "error"
    @spec.Warning => "warning"
  }
  "[\{sev}] \{d.code} (\{d.pointer}): \{d.message}"
}

///|
fn parse_raw_doc(
  path : String,
  text : String,
  diags : @spec.Diagnostics,
) -> @spec.Node raise @spec.SpecError {
  let (node, issues) = if path.to_lower().has_suffix(".json") ||
    text.trim().has_prefix("{") {
    @spec.parse_json_source(text)
  } else {
    @spec.parse_yaml_source(text)
  }
  for issue in issues {
    if issue.code.has_prefix("W-") {
      diags.warning(issue.code, issue.pointer, issue.message)
    } else {
      diags.error(issue.code, issue.pointer, issue.message)
    }
  }
  node
}

///|
/// Return true when `uri` starts with an RFC 3986 scheme (`ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"`).
fn has_uri_scheme(uri : String) -> Bool {
  if uri.is_empty() {
    return false
  }
  let c0 = uri[0]
  if !((c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z')) {
    return false
  }
  for i in 1..<uri.length() {
    let c = uri[i]
    if c == ':' {
      return true
    }
    let ok = (c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      (c >= '0' && c <= '9') ||
      c == '+' ||
      c == '-' ||
      c == '.'
    if !ok {
      return false
    }
  }
  false
}

///|
/// Normalize a POSIX slash-separated path into `(is_abs, leading_ups, segments)`,
/// preserving leading `..` on relative entry paths such as `../specs/api.yaml`.
fn normalize_fs_path(path : String) -> (Bool, Int32, Array[String]) {
  let is_abs = path.has_prefix("/")
  let mut leading_ups : Int32 = 0
  let stack : Array[String] = []
  for seg in path.split("/") {
    let s = seg.to_owned()
    if s.is_empty() || s == "." {
      continue
    } else if s == ".." {
      if !stack.is_empty() {
        ignore(stack.pop())
      } else if !is_abs {
        leading_ups += 1
      }
    } else {
      stack.push(s)
    }
  }
  (is_abs, leading_ups, stack)
}

///|
/// Return the normalized parent directory of `file_path`.
fn spec_root_dir(file_path : String) -> (Bool, Int32, Array[String]) {
  let (is_abs, leading_ups, segs) = normalize_fs_path(file_path)
  if !segs.is_empty() {
    ignore(segs.pop())
  }
  (is_abs, leading_ups, segs)
}

///|
/// Check that `target_uri` is a local filesystem path contained within
/// `root_dir` (blocking empty paths, URI schemes, backslashes, NUL bytes,
/// absolute-path escapes, and `..` traversal outside the entry spec's
/// directory) and return the path relative to `root_dir` for stable hashing.
fn validate_jailed_ref_path(
  target_uri : String,
  root_dir : (Bool, Int32, Array[String]),
) -> String raise @spec.SpecError {
  if target_uri.trim().is_empty() {
    raise @spec.SpecError("external $ref path must not be empty")
  }
  if target_uri.contains("\\") || target_uri.contains("\u{0}") {
    raise @spec.SpecError(
      "external $ref contains invalid path character: `\{target_uri}`",
    )
  }
  if has_uri_scheme(target_uri) {
    raise @spec.SpecError(
      "external $ref scheme is not allowed in local CLI loader: `\{target_uri}`",
    )
  }
  let (root_abs, root_ups, root_segs) = root_dir
  let (target_abs, target_ups, target_segs) = normalize_fs_path(target_uri)
  if target_abs != root_abs || target_ups != root_ups {
    raise @spec.SpecError(
      "external $ref escapes spec root directory: `\{target_uri}`",
    )
  }
  if target_segs.length() <= root_segs.length() {
    raise @spec.SpecError(
      "external $ref escapes spec root directory: `\{target_uri}`",
    )
  }
  for i in 0..<root_segs.length() {
    if target_segs[i] != root_segs[i] {
      raise @spec.SpecError(
        "external $ref escapes spec root directory: `\{target_uri}`",
      )
    }
  }
  let rel_segs : Array[String] = []
  for i in root_segs.length()..<target_segs.length() {
    rel_segs.push(target_segs[i])
  }
  rel_segs.join("/")
}

///|
/// True if an overlay node contains any non-internal `$ref` string (so we only
/// re-run external `$ref` bundling after applying an overlay that actually
/// introduces external references).
fn node_contains_external_ref(node : @spec.Node) -> Bool {
  match node {
    @spec.Object(obj) => {
      for entry in obj.entries {
        let (k, v) = entry
        if k == "$ref" {
          match v {
            @spec.Str(s) if s != "#" && !s.has_prefix("#/") => return true
            _ => ()
          }
        } else if node_contains_external_ref(v) {
          return true
        }
      }
      false
    }
    @spec.Array(items) => {
      for item in items {
        if node_contains_external_ref(item) {
          return true
        }
      }
      false
    }
    _ => false
  }
}

///|
fn load_spec_pipeline(
  spec_paths : Array[String],
  overlay_paths : Array[String],
  mode : @spec.Mode,
) -> (String, @spec.LoadedSpec) raise CliError {
  let diags = @spec.Diagnostics::new(mode~)
  let raw_parts : Array[String] = []
  let hashed_ext_uris : Map[String, Unit] = Map([])
  let nodes : Array[@spec.Node] = []
  let make_jailed_loader = (entry_path : String) => {
    let root = spec_root_dir(entry_path)
    (uri : String) => {
      let rel_key = validate_jailed_ref_path(uri, root)
      let content = @fs.read_file_to_string(uri) catch {
        @fs.IOError(msg) => raise @spec.SpecError(msg)
      }
      if !hashed_ext_uris.contains(rel_key) {
        hashed_ext_uris[rel_key] = ()
        raw_parts.push("# ref: \{rel_key}\n" + content)
      }
      content
    }
  }
  for path in spec_paths {
    let text = @fs.read_file_to_string(path) catch {
      @fs.IOError(msg) =>
        raise CliError("failed to read spec `\{path}`: \{msg}")
    }
    raw_parts.push(text)
    let node = parse_raw_doc(path, text, diags) catch {
      @spec.SpecError(msg) =>
        raise CliError("failed to parse spec `\{path}`: \{msg}")
    }
    let bundled = @spec.bundle_external_refs(
      node,
      base_uri=path,
      make_jailed_loader(path),
      diags,
    )
    nodes.push(bundled)
  }
  let mut combined = if nodes.length() == 1 {
    nodes[0]
  } else {
    @spec.merge_documents(nodes, diags)
  }
  for ov_path in overlay_paths {
    let ov_text = @fs.read_file_to_string(ov_path) catch {
      @fs.IOError(msg) =>
        raise CliError("failed to read overlay `\{ov_path}`: \{msg}")
    }
    raw_parts.push(ov_text)
    let ov_node = parse_raw_doc(ov_path, ov_text, diags) catch {
      @spec.SpecError(msg) =>
        raise CliError("failed to parse overlay `\{ov_path}`: \{msg}")
    }
    combined = @spec.apply_overlay(combined, ov_node, diags)
    // Only bundle external `$ref`s when the overlay itself introduced one.
    if node_contains_external_ref(ov_node) {
      combined = @spec.bundle_external_refs(
        combined,
        base_uri=ov_path,
        make_jailed_loader(ov_path),
        diags,
      )
    }
  }
  let loaded = @spec.load_node(combined, mode~, pre_diags=diags) catch {
    @spec.SpecError(msg) => raise CliError("failed to decode spec: \{msg}")
  }
  let raw_combined = if raw_parts.length() == 1 {
    raw_parts[0]
  } else {
    raw_parts.join("\n---\n")
  }
  (raw_combined, loaded)
}

///|
/// Execute CLI logic given raw `argv` (excluding `argv[0]`).
/// Returns `(exit_code, stdout_lines, stderr_lines)`.
pub async fn run_cli(
  args_list : Array[String],
) -> (Int32, Array[String], Array[String]) {
  let stdout : Array[String] = []
  let stderr : Array[String] = []
  let args = parse_args(args_list) catch {
    CliError(msg) => {
      stderr.push(msg)
      return (2, stdout, stderr)
    }
  }
  match args.subcommand {
    Help(text) => {
      stdout.push(text)
      return (0, stdout, stderr)
    }
    Version(text) => {
      stdout.push(text)
      return (0, stdout, stderr)
    }
    Diff => {
      let cfg = load_config(args) catch {
        CliError(msg) => {
          stderr.push("error: \{msg}")
          return (2, stdout, stderr)
        }
      }
      let mode : @spec.Mode = if args.lenient {
        @spec.Lenient
      } else {
        @spec.Strict
      }
      let (_, old_loaded) = load_spec_pipeline([args.diff_old_path], [], mode) catch {
        CliError(msg) => {
          stderr.push("error: \{msg}")
          return (1, stdout, stderr)
        }
      }
      let (_, new_loaded) = load_spec_pipeline([args.diff_new_path], [], mode) catch {
        CliError(msg) => {
          stderr.push("error: \{msg}")
          return (1, stdout, stderr)
        }
      }
      if !args.lenient &&
        (old_loaded.diags.has_errors() || new_loaded.diags.has_errors()) {
        for d in old_loaded.diags.copy_items() {
          stderr.push("old: " + format_diag(d))
        }
        for d in new_loaded.diags.copy_items() {
          stderr.push("new: " + format_diag(d))
        }
        stderr.push("error: spec loading failed (pass --lenient to ignore)")
        return (1, stdout, stderr)
      }
      let ir_opts = cfg.to_ir_options()
      let old_ir = @ir.build_ir(old_loaded, options=ir_opts) catch {
        @spec.SpecError(msg) => {
          stderr.push("error: old spec IR build failed: \{msg}")
          return (1, stdout, stderr)
        }
      }
      let new_ir = @ir.build_ir(new_loaded, options=ir_opts) catch {
        @spec.SpecError(msg) => {
          stderr.push("error: new spec IR build failed: \{msg}")
          return (1, stdout, stderr)
        }
      }
      if !args.lenient &&
        (old_ir.diags().has_errors() || new_ir.diags().has_errors()) {
        for d in old_ir.diags().copy_items() {
          stderr.push("old: " + format_diag(d))
        }
        for d in new_ir.diags().copy_items() {
          stderr.push("new: " + format_diag(d))
        }
        stderr.push("error: IR build failed (pass --lenient to ignore)")
        return (1, stdout, stderr)
      }
      let diff = @ir.diff_ir(old_ir, new_ir)
      if args.diff_json {
        stdout.push(diff.to_json().stringify())
      } else {
        stdout.push(diff.render_text())
      }
      let code : Int32 = if args.diff_fail_on_breaking && diff.has_breaking() {
        1
      } else {
        0
      }
      return (code, stdout, stderr)
    }
    _ => ()
  }
  let cfg = load_config(args) catch {
    CliError(msg) => {
      stderr.push("error: \{msg}")
      return (2, stdout, stderr)
    }
  }
  let mode : @spec.Mode = if args.lenient {
    @spec.Lenient
  } else {
    @spec.Strict
  }
  let spec_paths = if args.spec_paths.is_empty() {
    [args.spec_path]
  } else {
    args.spec_paths
  }
  let (raw_spec, loaded) = load_spec_pipeline(
    spec_paths,
    args.overlay_paths,
    mode,
  ) catch {
    CliError(msg) => {
      stderr.push("error: \{msg}")
      return (1, stdout, stderr)
    }
  }
  let spec_diag_items = loaded.diags.copy_items()
  for d in spec_diag_items {
    stderr.push(format_diag(d))
  }
  if loaded.diags.has_errors() && !args.lenient {
    stderr.push("error: spec loading failed (pass --lenient to ignore)")
    return (1, stdout, stderr)
  }
  let prev_diag_count = spec_diag_items.length()
  let ir = @ir.build_ir(loaded, options=cfg.to_ir_options()) catch {
    @spec.SpecError(msg) => {
      stderr.push("error: IR build failed: \{msg}")
      return (1, stdout, stderr)
    }
  }
  let all_ir_diags = ir.diags().copy_items()
  for i in prev_diag_count..<all_ir_diags.length() {
    stderr.push(format_diag(all_ir_diags[i]))
  }
  if ir.diags().has_errors() && !args.lenient {
    stderr.push("error: IR build failed (pass --lenient to ignore)")
    return (1, stdout, stderr)
  }

  match args.subcommand {
    Inspect => {
      stdout.push(@gen.inspect_report(ir, cfg))
      (0, stdout, stderr)
    }
    Generate => {
      let raw_project = @gen.generate(raw_spec, ir, cfg) catch {
        @doc.CodegenError(msg) => {
          stderr.push("error: code generation failed: \{msg}")
          return (1, stdout, stderr)
        }
      }
      let project = if args.format {
        format_project_with_moonfmt(raw_project) catch {
          e => {
            stderr.push("error: moonfmt formatting failed: \{e}")
            return (1, stdout, stderr)
          }
        }
      } else {
        raw_project
      }
      let summary = write_generated_project(args.out_dir, project) catch {
        @fs.IOError(msg) => {
          stderr.push("error: failed to write output: \{msg}")
          return (1, stdout, stderr)
        }
      }
      stdout.push(
        "Generated \{summary.written} files into \{args.out_dir} (spec SHA-256: \{project.spec_hash}).",
      )
      for rem in summary.removed {
        stdout.push("Removed stale generated file: \{rem}")
      }
      if cfg.emit_tests {
        let has_target_restriction = project.files
          .iter()
          .any(f => {
            f.path == "gentests/moon.pkg" &&
            f.content
            .split("\n")
            .any(line => line.trim().has_prefix("supported_targets = "))
          })
        if has_target_restriction {
          stdout.push(
            "Run generated tests in \{args.out_dir}: moon test (or moon test --target native / --target js / --target wasm).",
          )
        } else {
          stdout.push(
            "Run generated tests in \{args.out_dir}: moon test (all targets supported: wasm, wasm-gc, native, js).",
          )
        }
      }
      (0, stdout, stderr)
    }
    Check => {
      let raw_project = @gen.generate(raw_spec, ir, cfg) catch {
        @doc.CodegenError(msg) => {
          stderr.push("error: code generation failed: \{msg}")
          return (1, stdout, stderr)
        }
      }
      let project = if args.format {
        format_project_with_moonfmt(raw_project) catch {
          e => {
            stderr.push("error: moonfmt formatting failed: \{e}")
            return (1, stdout, stderr)
          }
        }
      } else {
        raw_project
      }
      let diffs = check_generated_project(args.out_dir, project) catch {
        @fs.IOError(msg) => {
          stderr.push("error: failed to check output: \{msg}")
          return (1, stdout, stderr)
        }
      }
      if diffs.is_empty() {
        stdout.push(
          "OK: \{args.out_dir} is up to date (\{project.files.length()} files, spec SHA-256: \{project.spec_hash}).",
        )
        (0, stdout, stderr)
      } else {
        stderr.push("DRIFT detected in \{args.out_dir}:")
        for d in diffs {
          stderr.push("  \{d}")
        }
        (1, stdout, stderr)
      }
    }
    Diff | Help(_) | Version(_) => (0, stdout, stderr)
  }
}

///|
/// Execute CLI logic given raw `argv` (excluding `argv[0]`).
/// Returns `(exit_code, combined_output_lines)` (stdout followed by stderr).
pub async fn run_with_args(args_list : Array[String]) -> (Int32, Array[String]) {
  let (code, stdout, stderr) = run_cli(args_list)
  let combined = stdout.copy()
  for line in stderr {
    combined.push(line)
  }
  (code, combined)
}
