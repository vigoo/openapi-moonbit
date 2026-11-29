// Deterministic multi-spec OpenAPI document merger (plan 7.6).
// Merges `paths`, `webhooks`, `components.*`, `tags`, `servers`, and `security`
// across multiple OpenAPI documents at the `Node` level before decoding.

///|
/// Order-insensitive semantic equality for OpenAPI `Node` trees so merging
/// identical definitions with reordered JSON/YAML keys never triggers a false
/// `E-merge-conflict`.
fn node_semantic_eq(a : Node, b : Node) -> Bool {
  match (a, b) {
    (Null, Null) => true
    (Bool(x), Bool(y)) => x == y
    (Number(x), Number(y)) =>
      if x == y {
        true
      } else {
        match (a.as_int64(), b.as_int64()) {
          (Some(ix), Some(iy)) => ix == iy
          _ =>
            match (a.as_double(), b.as_double()) {
              (Some(dx), Some(dy)) => dx == dy
              _ => false
            }
        }
      }
    (Str(x), Str(y)) => x == y
    (Array(xs), Array(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i in 0..<xs.length() {
        if !node_semantic_eq(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    (Object(ox), Object(oy)) => {
      let x_map : Map[String, Node] = Map([])
      for e in ox.entries {
        x_map[e.0] = e.1
      }
      let y_map : Map[String, Node] = Map([])
      for e in oy.entries {
        y_map[e.0] = e.1
      }
      if x_map.length() != y_map.length() {
        return false
      }
      for k, xv in x_map {
        match y_map.get(k) {
          Some(yv) => if !node_semantic_eq(xv, yv) { return false }
          None => return false
        }
      }
      true
    }
    _ => false
  }
}

///|
fn array_contains_semantic(items : Array[Node], target : Node) -> Bool {
  for item in items {
    if node_semantic_eq(item, target) {
      return true
    }
  }
  false
}

///|
fn merge_named_object(
  base : Array[(String, Node)],
  incoming : ObjectNode,
  pointer_prefix : String,
  diags : Diagnostics,
) -> Array[(String, Node)] {
  let out = base.copy()
  let existing : Map[String, Node] = Map([])
  for entry in out {
    existing[entry.0] = entry.1
  }
  for entry in incoming.entries {
    let (key, value) = entry
    match existing.get(key) {
      None => {
        existing[key] = value
        out.push((key, value))
      }
      Some(prev) =>
        if !node_semantic_eq(prev, value) {
          diags.unsupported(
            "E-merge-conflict",
            pointer_join(pointer_prefix, key),
            "conflicting definition for \"\{key}\" while merging specs",
          )
        }
    }
  }
  out
}

///|
fn merge_path_item_nodes(
  base_node : Node,
  inc_node : Node,
  pointer_prefix : String,
  path : String,
  diags : Diagnostics,
) -> Node {
  match (base_node, inc_node) {
    (Object(b), Object(inc)) => {
      let out = b.entries.copy()
      let existing : Map[String, Node] = Map([])
      for entry in out {
        existing[entry.0] = entry.1
      }
      for entry in inc.entries {
        let (k, v) = entry
        match existing.get(k) {
          None => {
            existing[k] = v
            out.push((k, v))
          }
          Some(prev) =>
            if !node_semantic_eq(prev, v) {
              if k == "parameters" {
                match (prev, v) {
                  (Array(a), Array(b)) => {
                    let combined = a.copy()
                    for item in b {
                      if !array_contains_semantic(combined, item) {
                        combined.push(item)
                      }
                    }
                    set_or_append_entry(out, k, Array(combined))
                    continue
                  }
                  _ => ()
                }
              }
              diags.unsupported(
                "E-merge-conflict",
                pointer_join(pointer_join(pointer_prefix, path), k),
                "conflicting path item entry \"\{k}\" on \"\{path}\" while merging specs",
              )
            }
        }
      }
      Object({ entries: out, })
    }
    _ => {
      if !node_semantic_eq(base_node, inc_node) {
        diags.unsupported(
          "E-merge-conflict",
          pointer_join(pointer_prefix, path),
          "conflicting path item for \"\{path}\" while merging specs",
        )
      }
      base_node
    }
  }
}

///|
fn merge_paths_object(
  base : Array[(String, Node)],
  incoming : ObjectNode,
  pointer_prefix : String,
  diags : Diagnostics,
) -> Array[(String, Node)] {
  let out = base.copy()
  let index_by_path : Map[String, Int32] = Map([])
  for i, entry in out {
    index_by_path[entry.0] = i
  }
  for entry in incoming.entries {
    let (path, item_node) = entry
    match index_by_path.get(path) {
      None => {
        index_by_path[path] = out.length()
        out.push((path, item_node))
      }
      Some(idx) =>
        out[idx] = (
          path,
          merge_path_item_nodes(
            out[idx].1,
            item_node,
            pointer_prefix,
            path,
            diags,
          ),
        )
    }
  }
  out
}

///|
fn merge_components_object(
  base : Array[(String, Node)],
  incoming : ObjectNode,
  diags : Diagnostics,
) -> Array[(String, Node)] {
  let out = base.copy()
  let index_by_sec : Map[String, Int32] = Map([])
  for i, entry in out {
    index_by_sec[entry.0] = i
  }
  for entry in incoming.entries {
    let (sec, sec_node) = entry
    match index_by_sec.get(sec) {
      None => {
        index_by_sec[sec] = out.length()
        out.push((sec, sec_node))
      }
      Some(idx) =>
        match (out[idx].1, sec_node) {
          (Object(base_sec), Object(inc_sec)) => {
            let merged = merge_named_object(
              base_sec.entries,
              inc_sec,
              pointer_join("/components", sec),
              diags,
            )
            out[idx] = (sec, Object({ entries: merged, }))
          }
          _ =>
            if !node_semantic_eq(out[idx].1, sec_node) {
              diags.unsupported(
                "E-merge-conflict",
                pointer_join("/components", sec),
                "conflicting components section \"\{sec}\" while merging specs",
              )
            }
        }
    }
  }
  out
}

///|
fn merge_unique_array_by_key(
  base : Array[Node],
  incoming : Array[Node],
  key_field : String,
) -> Array[Node] {
  let out = base.copy()
  let seen : Map[String, Unit] = Map([])
  for item in out {
    match item {
      Object(o) =>
        match o.get(key_field) {
          Some(Str(k)) => seen[k] = ()
          _ => ()
        }
      _ => ()
    }
  }
  for item in incoming {
    let key : String? = match item {
      Object(o) =>
        match o.get(key_field) {
          Some(Str(k)) => Some(k)
          _ => None
        }
      _ => None
    }
    match key {
      Some(k) =>
        if !seen.contains(k) {
          seen[k] = ()
          out.push(item)
        }
      None => if !array_contains_semantic(out, item) { out.push(item) }
    }
  }
  out
}

///|
fn set_or_append_entry(
  entries : Array[(String, Node)],
  key : String,
  value : Node,
) -> Unit {
  for i in 0..<entries.length() {
    if entries[i].0 == key {
      entries[i] = (key, value)
      return
    }
  }
  entries.push((key, value))
}

///|
/// Merge one or more OpenAPI `Node` trees into a single combined document.
/// The first document supplies `openapi` and `info`; subsequent documents
/// contribute `paths`, `webhooks`, `components`, `tags`, `servers`, and
/// `security`. Conflicting definitions emit `E-merge-conflict` (error in
/// Strict mode, warning in Lenient mode).
pub fn merge_documents(docs : Array[Node], diags : Diagnostics) -> Node {
  if docs.is_empty() {
    return Object(ObjectNode::new())
  }
  if docs.length() == 1 {
    return docs[0]
  }
  let result_entries : Array[(String, Node)] = match docs[0] {
    Object(o) => o.entries.copy()
    _ => {
      diags.error("E-type", "", "base document for merge must be an object")
      return docs[0]
    }
  }
  for idx in 1..<docs.length() {
    let inc_obj = match docs[idx] {
      Object(o) => o
      _ => {
        diags.error(
          "E-type",
          "",
          "document #\{idx} for merge must be an object",
        )
        continue
      }
    }
    let cur = Object({ entries: result_entries, })
    let cur_obj = match cur {
      Object(o) => o
      _ => ObjectNode::new()
    }
    // Upgrade `openapi` version to 3.1.x if an incoming spec uses 3.1.x.
    match (cur_obj.get("openapi"), inc_obj.get("openapi")) {
      (Some(Str(cur_ver)), Some(Str(inc_ver))) =>
        if !cur_ver.has_prefix("3.1") && inc_ver.has_prefix("3.1") {
          set_or_append_entry(result_entries, "openapi", Str(inc_ver))
        }
      _ => ()
    }
    match inc_obj.get("$defs") {
      Some(Object(inc_defs)) => {
        let base_defs = match cur_obj.get("$defs") {
          Some(Object(bd)) => bd.entries
          _ => []
        }
        set_or_append_entry(
          result_entries,
          "$defs",
          Object({
            entries: merge_named_object(base_defs, inc_defs, "/$defs", diags),
          }),
        )
      }
      _ => ()
    }
    match inc_obj.get("paths") {
      Some(Object(inc_paths)) => {
        let base_paths = match cur_obj.get("paths") {
          Some(Object(bp)) => bp.entries
          _ => []
        }
        set_or_append_entry(
          result_entries,
          "paths",
          Object({
            entries: merge_paths_object(base_paths, inc_paths, "/paths", diags),
          }),
        )
      }
      _ => ()
    }
    match inc_obj.get("webhooks") {
      Some(Object(inc_wh)) => {
        let base_wh = match cur_obj.get("webhooks") {
          Some(Object(bw)) => bw.entries
          _ => []
        }
        set_or_append_entry(
          result_entries,
          "webhooks",
          Object({
            entries: merge_paths_object(base_wh, inc_wh, "/webhooks", diags),
          }),
        )
      }
      _ => ()
    }
    match inc_obj.get("components") {
      Some(Object(inc_comps)) => {
        let base_comps = match cur_obj.get("components") {
          Some(Object(bc)) => bc.entries
          _ => []
        }
        set_or_append_entry(
          result_entries,
          "components",
          Object({
            entries: merge_components_object(base_comps, inc_comps, diags),
          }),
        )
      }
      _ => ()
    }
    match inc_obj.get("tags") {
      Some(Array(inc_tags)) => {
        let base_tags = match cur_obj.get("tags") {
          Some(Array(bt)) => bt
          _ => []
        }
        set_or_append_entry(
          result_entries,
          "tags",
          Array(merge_unique_array_by_key(base_tags, inc_tags, "name")),
        )
      }
      _ => ()
    }
    match inc_obj.get("servers") {
      Some(Array(inc_servers)) => {
        let base_servers = match cur_obj.get("servers") {
          Some(Array(bs)) => bs
          _ => []
        }
        set_or_append_entry(
          result_entries,
          "servers",
          Array(merge_unique_array_by_key(base_servers, inc_servers, "url")),
        )
      }
      _ => ()
    }
    match inc_obj.get("security") {
      Some(Array(inc_sec)) => {
        let base_sec = match cur_obj.get("security") {
          Some(Array(bs)) => bs.copy()
          _ => []
        }
        for s in inc_sec {
          if !array_contains_semantic(base_sec, s) {
            base_sec.push(s)
          }
        }
        set_or_append_entry(result_entries, "security", Array(base_sec))
      }
      _ => ()
    }
  }
  Object({ entries: result_entries, })
}
