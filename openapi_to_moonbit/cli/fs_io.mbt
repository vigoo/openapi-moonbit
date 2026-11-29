// Filesystem I/O for `generate` (with manifest-based stale-file cleanup)
// and `check` (regenerate-in-memory diff) (plan 5.6, 5.8).

///|
#derive(Debug, Eq)
pub(all) struct WriteSummary {
  written : Int32
  removed : Array[String]
}

///|
pub fn join_path(dir : String, rel : String) -> String {
  if dir.is_empty() || dir == "." {
    rel
  } else {
    @path.Path(dir).join(@path.Path(rel)).normalize().to_string()
  }
}

///|
fn parent_dir(path : String) -> String? {
  let clean = @path.Path(path).normalize()
  let parent = clean.dirname()
  let p_str = parent.to_string()
  if p_str.is_empty() || p_str == "." || p_str == clean.to_string() {
    None
  } else {
    Some(p_str)
  }
}

///|
pub fn ensure_dir_recursive(path : String) -> Unit raise @fs.IOError {
  let clean = @path.Path(path).normalize().to_string()
  if clean.is_empty() || clean == "." || clean == "/" {
    return
  }
  if @fs.path_exists(clean) {
    if !@fs.is_dir(clean) {
      raise @fs.IOError("path exists and is not a directory: \{clean}")
    }
    return
  }
  match parent_dir(clean) {
    Some(p) => ensure_dir_recursive(p)
    None => ()
  }
  if !@fs.path_exists(clean) {
    @fs.create_dir(clean)
  }
}

///|
/// Parse `.openapi-moonbit-manifest` text into relative owned file paths.
pub fn parse_manifest(text : String) -> Array[String] {
  let out : Array[String] = []
  for raw in text.split("\n") {
    let line = raw.trim().to_owned()
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    out.push(line)
  }
  out
}

///|
/// Guard against path traversal in manifests or emitted file lists.
fn is_safe_relative_path(rel : String) -> Bool {
  if rel.is_empty() ||
    rel.has_prefix("/") ||
    rel.contains("\\") ||
    rel.contains("\u{0}") {
    return false
  }
  for seg in rel.split("/") {
    if seg == ".." || seg == "." || seg.is_empty() {
      return false
    }
  }
  true
}

///|
/// Write `project` to `out_dir`, removing any files owned by a previous
/// `.openapi-moonbit-manifest` that are no longer emitted, while never
/// touching unowned hand-written files. Writes `.openapi-moonbit-manifest` last
/// so an interrupted write never claims unwritten files.
pub fn write_generated_project(
  out_dir : String,
  project : @gen.GeneratedProject,
) -> WriteSummary raise @fs.IOError {
  for file in project.files {
    if !is_safe_relative_path(file.path) {
      raise @fs.IOError("unsafe generated file path: \{file.path}")
    }
  }
  ensure_dir_recursive(out_dir)

  let new_owned : Map[String, Bool] = Map([])
  for p in project.manifest {
    new_owned[p] = true
  }
  new_owned[".openapi-moonbit-manifest"] = true

  let removed : Array[String] = []
  let manifest_path = join_path(out_dir, ".openapi-moonbit-manifest")
  let old_entries : Array[String] = if @fs.path_exists(manifest_path) &&
    !@fs.is_dir(manifest_path) {
    parse_manifest(@fs.read_file_to_string(manifest_path))
  } else {
    []
  }

  // 1. Pre-remove any stale file that is an ancestor directory of a new file
  //    (handles file-to-directory transitions cleanly).
  let needed_ancestors : Map[String, Unit] = Map([])
  for file in project.files {
    let mut cur = parent_dir(file.path)
    while true {
      match cur {
        Some(dir) if dir != "" && dir != "." => {
          needed_ancestors[dir] = ()
          cur = parent_dir(dir)
        }
        _ => break
      }
    }
  }
  let pre_removed : Map[String, Unit] = Map([])
  for rel in old_entries {
    if is_safe_relative_path(rel) &&
      !new_owned.contains(rel) &&
      needed_ancestors.contains(rel) {
      let full = join_path(out_dir, rel)
      if @fs.path_exists(full) && !@fs.is_dir(full) {
        @fs.remove_file(full)
        removed.push(rel)
        pre_removed[rel] = ()
      }
    }
  }

  // 2. Write all new non-manifest files first.
  let mut written : Int32 = 0
  let mut manifest_file : @gen.GeneratedFile? = None
  for file in project.files {
    if file.path == ".openapi-moonbit-manifest" {
      manifest_file = Some(file)
      continue
    }
    let full = join_path(out_dir, file.path)
    match parent_dir(full) {
      Some(p) => ensure_dir_recursive(p)
      None => ()
    }
    @fs.write_string_to_file(full, file.content)
    written += 1
  }

  // 3. Delete remaining stale files while the old manifest is still intact on
  //    disk (so a partial failure still lets a retry clean up stale files).
  for rel in old_entries {
    if is_safe_relative_path(rel) &&
      !new_owned.contains(rel) &&
      !pre_removed.contains(rel) {
      let full = join_path(out_dir, rel)
      if @fs.path_exists(full) && !@fs.is_dir(full) {
        @fs.remove_file(full)
        removed.push(rel)
      }
    }
  }

  // 4. Write `.openapi-moonbit-manifest` last as the atomic commit point.
  match manifest_file {
    Some(mf) => {
      @fs.write_string_to_file(join_path(out_dir, mf.path), mf.content)
      written += 1
    }
    None => ()
  }
  { written, removed, }
}

///|
fn first_diff_line(expected : String, actual : String) -> Int32 {
  let exp_lines : Array[String] = expected
    .split("\n")
    .map(v => v.to_owned())
    .collect()
  let act_lines : Array[String] = actual
    .split("\n")
    .map(v => v.to_owned())
    .collect()
  let limit = if exp_lines.length() < act_lines.length() {
    exp_lines.length()
  } else {
    act_lines.length()
  }
  for i in 0..<limit {
    if exp_lines[i] != act_lines[i] {
      return i + 1
    }
  }
  limit + 1
}

///|
/// Compare `project` against files currently on disk in `out_dir`.
/// Returns an empty array when disk matches `project` byte-for-byte and has no
/// stale owned files.
pub fn check_generated_project(
  out_dir : String,
  project : @gen.GeneratedProject,
) -> Array[String] raise @fs.IOError {
  for file in project.files {
    if !is_safe_relative_path(file.path) {
      raise @fs.IOError("unsafe generated file path: \{file.path}")
    }
  }
  let diffs : Array[String] = []
  let new_owned : Map[String, Bool] = Map([])
  for p in project.manifest {
    new_owned[p] = true
  }
  new_owned[".openapi-moonbit-manifest"] = true

  for file in project.files {
    let full = join_path(out_dir, file.path)
    if !@fs.path_exists(full) {
      diffs.push("missing: \{file.path}")
    } else if @fs.is_dir(full) {
      diffs.push("modified: \{file.path} (expected file, found directory)")
    } else {
      let actual = @fs.read_file_to_string(full)
      if actual != file.content {
        let line = first_diff_line(file.content, actual)
        diffs.push("modified: \{file.path} (first difference at line \{line})")
      }
    }
  }

  let manifest_path = join_path(out_dir, ".openapi-moonbit-manifest")
  if @fs.path_exists(manifest_path) && !@fs.is_dir(manifest_path) {
    let old_text = @fs.read_file_to_string(manifest_path)
    for rel in parse_manifest(old_text) {
      if is_safe_relative_path(rel) && !new_owned.contains(rel) {
        let full = join_path(out_dir, rel)
        if @fs.path_exists(full) && !@fs.is_dir(full) {
          diffs.push("stale: \{rel}")
        }
      }
    }
  }

  diffs
}
