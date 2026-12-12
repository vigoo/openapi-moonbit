// Stable top-level library facade for `vigoo/openapi_to_moonbit` (plan 7.9).
// Re-exports a cohesive sans-IO pipeline covering YAML/JSON loading, multi-spec
// merging, OpenAPI Overlays 1.0, external $ref bundling, IR building, IR
// visitor/transformer hooks, API-surface diffing, and client generation across
// all targets (`native`, `js`, `wasm`, `wasm-gc`).

///|
/// Semantic version of the `openapi_to_moonbit` generator.
pub fn generator_version() -> String {
  "0.1.1"
}

///|
/// Load an OpenAPI 3.0 / 3.1 YAML specification.
pub fn load_yaml(
  text : String,
  mode~ : @spec.Mode = @spec.Strict,
) -> @spec.LoadedSpec raise @spec.SpecError {
  @spec.load_yaml(text, mode~)
}

///|
/// Load an OpenAPI 3.0 / 3.1 JSON specification.
pub fn load_json(
  text : String,
  mode~ : @spec.Mode = @spec.Strict,
) -> @spec.LoadedSpec raise @spec.SpecError {
  @spec.load_json(text, mode~)
}

///|
/// Build the semantic IR from a loaded spec.
pub fn build_ir(
  loaded : @spec.LoadedSpec,
  options~ : @ir.IrOptions = @ir.IrOptions::default(),
) -> @ir.IrModel raise @spec.SpecError {
  @ir.build_ir(loaded, options~)
}

///|
/// Compare two `IrModel`s and return classified breaking vs non-breaking changes.
pub fn diff_ir(old_ir : @ir.IrModel, new_ir : @ir.IrModel) -> @ir.ApiDiff {
  @ir.diff_ir(old_ir, new_ir)
}

///|
/// Compare two OpenAPI YAML/JSON specs and return classified API-surface changes.
pub fn diff_specs(
  old_text : String,
  new_text : String,
  options~ : @ir.IrOptions = @ir.IrOptions::default(),
  mode~ : @spec.Mode = @spec.Lenient,
) -> @ir.ApiDiff raise @spec.SpecError {
  let parse = (txt : String) => {
    if txt.trim().has_prefix("{") {
      @spec.load_json(txt, mode~)
    } else {
      @spec.load_yaml(txt, mode~)
    }
  }
  let old_ir = @ir.build_ir(parse(old_text), options~)
  let new_ir = @ir.build_ir(parse(new_text), options~)
  @ir.diff_ir(old_ir, new_ir)
}

///|
/// Generate a deterministic MoonBit client project from an `IrModel`.
pub fn generate(
  raw_spec : String,
  ir : @ir.IrModel,
  cfg : @config.GeneratorConfig,
  post_process? : (Array[@gen.GeneratedFile]) -> Array[@gen.GeneratedFile],
) -> @gen.GeneratedProject raise @doc.CodegenError {
  @gen.generate_with_hooks(raw_spec, ir, cfg, post_process?)
}

///|
/// Render a human-readable OpenAPI construct coverage report.
pub fn inspect_report(
  ir : @ir.IrModel,
  cfg : @config.GeneratorConfig,
) -> String {
  @gen.inspect_report(ir, cfg)
}

///|
/// Fluent, sans-IO pipeline builder for programmatic OpenAPI → MoonBit client
/// generation with overlays, multi-spec merging, external `$ref` bundling, IR
/// transformation hooks, and file post-processing.
pub struct Pipeline {
  priv specs : Array[(String, Bool)]
  priv overlays : Array[(String, Bool)]
  priv mut cfg : @config.GeneratorConfig
  priv mut mode : @spec.Mode
  priv mut hooks : @ir.IrHooks
  priv mut post_process : ((Array[@gen.GeneratedFile]) -> Array[
    @gen.GeneratedFile,
  ])?
  priv mut external_loader : (String, (String) -> String raise @spec.SpecError)?
}

///|
/// Start a pipeline from an OpenAPI 3.0 / 3.1 YAML specification string.
pub fn Pipeline::from_yaml(text : String) -> Pipeline {
  {
    specs: [(text, false)],
    overlays: [],
    cfg: @config.GeneratorConfig::default(),
    mode: @spec.Strict,
    hooks: @ir.IrHooks::empty(),
    post_process: None,
    external_loader: None,
  }
}

///|
/// Start a pipeline from an OpenAPI 3.0 / 3.1 JSON specification string.
pub fn Pipeline::from_json(text : String) -> Pipeline {
  {
    specs: [(text, true)],
    overlays: [],
    cfg: @config.GeneratorConfig::default(),
    mode: @spec.Strict,
    hooks: @ir.IrHooks::empty(),
    post_process: None,
    external_loader: None,
  }
}

///|
/// Merge an additional OpenAPI YAML spec into this pipeline.
pub fn Pipeline::merge_yaml(self : Pipeline, text : String) -> Pipeline {
  self.specs.push((text, false))
  self
}

///|
/// Merge an additional OpenAPI JSON spec into this pipeline.
pub fn Pipeline::merge_json(self : Pipeline, text : String) -> Pipeline {
  self.specs.push((text, true))
  self
}

///|
/// Apply an OpenAPI Overlay 1.0 YAML document before decoding.
pub fn Pipeline::with_overlay_yaml(self : Pipeline, text : String) -> Pipeline {
  self.overlays.push((text, false))
  self
}

///|
/// Apply an OpenAPI Overlay 1.0 JSON document before decoding.
pub fn Pipeline::with_overlay_json(self : Pipeline, text : String) -> Pipeline {
  self.overlays.push((text, true))
  self
}

///|
/// Supply a sans-IO external `$ref` loader callback.
pub fn Pipeline::with_external_loader(
  self : Pipeline,
  base_uri~ : String = "",
  loader : (String) -> String raise @spec.SpecError,
) -> Pipeline {
  self.external_loader = Some((base_uri, loader))
  self
}

///|
/// Set the `GeneratorConfig` controlling module layout, naming, and codegen options.
pub fn Pipeline::with_config(
  self : Pipeline,
  cfg : @config.GeneratorConfig,
) -> Pipeline {
  self.cfg = cfg
  self
}

///|
/// Set the diagnostic severity mode (`@spec.Strict` or `@spec.Lenient`).
pub fn Pipeline::with_mode(self : Pipeline, mode : @spec.Mode) -> Pipeline {
  self.mode = mode
  self
}

///|
/// Register IR transformation hooks applied after lowering and before code emission.
pub fn Pipeline::with_ir_hooks(
  self : Pipeline,
  hooks : @ir.IrHooks,
) -> Pipeline {
  self.hooks = hooks
  self
}

///|
/// Register a post-processing callback to inspect or rewrite emitted `GeneratedFile`s.
pub fn Pipeline::with_post_process(
  self : Pipeline,
  hook : (Array[@gen.GeneratedFile]) -> Array[@gen.GeneratedFile],
) -> Pipeline {
  self.post_process = Some(hook)
  self
}

///|
/// Run parsing, bundling, merging, overlay application, IR lowering, and IR
/// transformation hooks, returning `(raw_combined_text, IrModel)`.
pub fn Pipeline::build_ir(
  self : Pipeline,
) -> (String, @ir.IrModel) raise @spec.SpecError {
  let diags = @spec.Diagnostics::new(mode=self.mode)
  let nodes : Array[@spec.Node] = []
  let raw_parts : Array[String] = []
  let hashed_ext_uris : Map[String, Unit] = Map([])
  let wrap_loader = (loader : (String) -> String raise @spec.SpecError) => {
    (uri : String) => {
      let content = loader(uri)
      if !hashed_ext_uris.contains(uri) {
        hashed_ext_uris[uri] = ()
        raw_parts.push("# ref: \{uri}\n" + content)
      }
      content
    }
  }
  for pair in self.specs {
    let (txt, is_json) = pair
    raw_parts.push(txt)
    let (node, issues) = if is_json {
      @spec.parse_json_source(txt)
    } else {
      @spec.parse_yaml_source(txt)
    }
    for issue in issues {
      if issue.code.has_prefix("W-") {
        diags.warning(issue.code, issue.pointer, issue.message)
      } else {
        diags.error(issue.code, issue.pointer, issue.message)
      }
    }
    let bundled = match self.external_loader {
      Some((base_uri, loader)) =>
        @spec.bundle_external_refs(node, base_uri~, wrap_loader(loader), diags)
      None => node
    }
    nodes.push(bundled)
  }
  let mut combined = if nodes.length() == 1 {
    nodes[0]
  } else {
    @spec.merge_documents(nodes, diags)
  }
  for ov in self.overlays {
    let (ov_txt, is_json) = ov
    raw_parts.push(ov_txt)
    let (ov_node, ov_issues) = if is_json {
      @spec.parse_json_source(ov_txt)
    } else {
      @spec.parse_yaml_source(ov_txt)
    }
    for issue in ov_issues {
      if issue.code.has_prefix("W-") {
        diags.warning(issue.code, issue.pointer, issue.message)
      } else {
        diags.error(issue.code, issue.pointer, issue.message)
      }
    }
    combined = @spec.apply_overlay(combined, ov_node, diags)
  }
  if !self.overlays.is_empty() {
    match self.external_loader {
      Some((base_uri, loader)) =>
        combined = @spec.bundle_external_refs(
          combined,
          base_uri~,
          wrap_loader(loader),
          diags,
        )
      None => ()
    }
  }
  let loaded = @spec.load_node(combined, mode=self.mode, pre_diags=diags)
  if self.mode is @spec.Strict && loaded.diags.has_errors() {
    let errs : Array[String] = []
    for d in loaded.diags.copy_items() {
      if d.severity is @spec.Error {
        errs.push("\{d.code} (\{d.pointer}): \{d.message}")
      }
    }
    let joined = errs.join("; ")
    raise @spec.SpecError("spec loading failed in Strict mode: \{joined}")
  }
  let ir = @ir.build_ir(loaded, options=self.cfg.to_ir_options())
  if self.mode is @spec.Strict && ir.diags().has_errors() {
    let errs : Array[String] = []
    for d in ir.diags().copy_items() {
      if d.severity is @spec.Error {
        errs.push("\{d.code} (\{d.pointer}): \{d.message}")
      }
    }
    let joined = errs.join("; ")
    raise @spec.SpecError("IR build failed in Strict mode: \{joined}")
  }
  let transformed = ir.transform(self.hooks)
  let raw_combined = if raw_parts.length() == 1 {
    raw_parts[0]
  } else {
    raw_parts.join("\n---\n")
  }
  (raw_combined, transformed)
}

///|
/// Execute the full pipeline and return the generated MoonBit project.
pub fn Pipeline::generate(self : Pipeline) -> @gen.GeneratedProject raise Error {
  self.cfg.validate()
  let (raw, ir) = self.build_ir()
  @gen.generate_with_hooks(raw, ir, self.cfg, post_process?=self.post_process)
}
