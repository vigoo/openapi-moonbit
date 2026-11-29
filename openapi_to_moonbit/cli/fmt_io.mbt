// In-memory canonical formatting of generated `.mbt`, `moon.pkg`, and `moon.mod`
// files through the installed `moonfmt` binary so `moon fmt --check` and
// `openapi-moonbit check` agree byte-for-byte.

///|
fn moonfmt_file_type(path : String) -> String? {
  if path.has_suffix(".mbt") {
    Some("mbt")
  } else if path.has_suffix(".mbt.md") {
    Some("md")
  } else if path == "moon.pkg" || path.has_suffix("/moon.pkg") {
    Some("pkg")
  } else if path == "moon.mod" || path.has_suffix("/moon.mod") {
    Some("mod")
  } else {
    None
  }
}

///|
async fn run_moonfmt_once(
  file_path : String,
  content : String,
  file_type : String,
) -> String {
  let (in_shared, writer) = @process.write_to_process()
  let mut in_shared_closed = false
  let mut writer_closed = false
  defer {
    if !in_shared_closed {
      in_shared.close()
    }
    if !writer_closed {
      writer.close()
    }
  }
  let (reader, out_shared) = @process.read_from_process()
  let mut reader_closed = false
  let mut out_shared_closed = false
  defer {
    if !out_shared_closed {
      out_shared.close()
    }
    if !reader_closed {
      reader.close()
    }
  }
  let (err_reader, err_shared) = @process.read_from_process()
  let mut err_reader_closed = false
  let mut err_shared_closed = false
  defer {
    if !err_shared_closed {
      err_shared.close()
    }
    if !err_reader_closed {
      err_reader.close()
    }
  }

  let mut formatted = content
  let mut stderr_text = ""
  let mut exit_code : Int32 = 0
  @async.with_task_group(group => {
    let proc = @process.spawn(
      group,
      "moonfmt",
      ["-", "-file-type", file_type],
      stdin=@process.Shared(in_shared),
      stdout=@process.Shared(out_shared),
      stderr=@process.Shared(err_shared),
    )
    in_shared.close()
    in_shared_closed = true
    out_shared.close()
    out_shared_closed = true
    err_shared.close()
    err_shared_closed = true

    group.spawn_bg(() => {
      defer {
        writer.close()
        writer_closed = true
      }
      // Swallow EPIPE if moonfmt exits early on a syntax error so proc.wait()
      // surfaces the real exit code and stderr diagnostic.
      writer.write(@utf8.encode(content)[:]) catch {
        _ => ()
      }
    })
    group.spawn_bg(() => {
      defer {
        err_reader.close()
        err_reader_closed = true
      }
      let err_bytes = err_reader.read_all() catch { _ => return }
      stderr_text = @utf8.decode_lossy(err_bytes[:]).trim().to_owned()
    })
    let out_bytes = {
      defer {
        reader.close()
        reader_closed = true
      }
      reader.read_all()
    }
    exit_code = proc.wait()
    if exit_code == 0 {
      formatted = @utf8.decode_lossy(out_bytes[:])
    }
  })
  if exit_code != 0 {
    let detail = if stderr_text.is_empty() { "" } else { ": " + stderr_text }
    raise CliError(
      "moonfmt failed on \{file_path} with exit code \{exit_code}\{detail}",
    )
  }
  formatted
}

///|
/// Format all `.mbt`, `moon.pkg`, and `moon.mod` files in `project` via
/// `moonfmt` (in parallel with bounded concurrency), preserving file order and
/// manifest.
pub async fn format_project_with_moonfmt(
  project : @gen.GeneratedProject,
) -> @gen.GeneratedProject {
  let out : Array[@gen.GeneratedFile] = project.files.copy()
  let sem = @semaphore.Semaphore(8)
  @async.with_task_group(group => {
    for i, file in project.files {
      match moonfmt_file_type(file.path) {
        Some(ft) => {
          let idx = i
          let f = file
          group.spawn_bg(() => {
            sem.acquire()
            defer sem.release()
            let formatted = run_moonfmt_once(f.path, f.content, ft)
            out[idx] = { path: f.path, content: formatted, }
          })
        }
        None => ()
      }
    }
  })
  { ..project, files: out, }
}
