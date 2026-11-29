// RFC 3986 percent-encoding, OpenAPI path template expansion, and URL joining.

///|
/// Errors raised while expanding path templates or validating URL components.
#derive(Debug, Eq)
pub(all) suberror EncodingError {
  /// A `{param}` placeholder in the path template had no matching parameter value.
  MissingPathParam(String)
  /// Malformed path template syntax or invalid parameter value.
  InvalidValue(String)
}

///|
/// OpenAPI 3.0/3.1 path parameter serialization style (RFC 6570).
#derive(Debug, Eq)
pub(all) enum PathStyle {
  /// Default RFC 6570 simple expansion (`a,b,c`).
  Simple
  /// Dot-prefixed label expansion (`.a,b,c` or `.a.b.c`).
  Label
  /// Semicolon-prefixed matrix expansion (`;id=a,b,c` or `;id=a;id=b`).
  Matrix
}

///|
fn hex_upper(nibble : Int32) -> Char {
  match nibble {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'A'
    11 => 'B'
    12 => 'C'
    13 => 'D'
    14 => 'E'
    _ => 'F'
  }
}

///|
/// RFC 3986 percent-encoding over UTF-8 bytes via
/// `moonbitlang/core/encoding/percent`: leaves only unreserved characters
/// (`A-Za-z0-9-._~`) literal and encodes every other byte as `%XX`.
pub fn percent_encode(text : String) -> String {
  @percent.encode(text[:])
}

///|
/// Format an array path parameter according to OpenAPI 3.0 `style` + `explode`.
/// Each element is percent-encoded.
pub fn format_path_array(
  name : String,
  values : Array[String],
  style~ : PathStyle = Simple,
  explode~ : Bool = false,
) -> String {
  let encoded = values.map(percent_encode)
  match style {
    Simple => encoded.join(",")
    Label =>
      if encoded.is_empty() {
        "."
      } else {
        "." + encoded.join(if explode { "." } else { "," })
      }
    Matrix => {
      let enc_name = percent_encode(name)
      if encoded.is_empty() {
        ";" + enc_name
      } else if explode {
        let parts : Array[String] = []
        for v in encoded {
          parts.push(";" + enc_name + "=" + v)
        }
        parts.join("")
      } else {
        ";" + enc_name + "=" + encoded.join(",")
      }
    }
  }
}

///|
/// Format an object path parameter according to OpenAPI 3.0 `style` + `explode`.
pub fn format_path_object(
  name : String,
  entries : Array[(String, String)],
  style~ : PathStyle = Simple,
  explode~ : Bool = false,
) -> String {
  match style {
    Simple => {
      let parts : Array[String] = []
      for entry in entries {
        let (k, v) = entry
        if explode {
          parts.push(percent_encode(k) + "=" + percent_encode(v))
        } else {
          parts.push(percent_encode(k))
          parts.push(percent_encode(v))
        }
      }
      parts.join(",")
    }
    Label => {
      let parts : Array[String] = []
      for entry in entries {
        let (k, v) = entry
        if explode {
          parts.push(percent_encode(k) + "=" + percent_encode(v))
        } else {
          parts.push(percent_encode(k))
          parts.push(percent_encode(v))
        }
      }
      "." + parts.join(if explode { "." } else { "," })
    }
    Matrix => {
      let enc_name = percent_encode(name)
      if entries.is_empty() {
        ";" + enc_name
      } else if explode {
        let parts : Array[String] = []
        for entry in entries {
          let (k, v) = entry
          parts.push(";" + percent_encode(k) + "=" + percent_encode(v))
        }
        parts.join("")
      } else {
        let parts : Array[String] = []
        for entry in entries {
          let (k, v) = entry
          parts.push(percent_encode(k))
          parts.push(percent_encode(v))
        }
        ";" + enc_name + "=" + parts.join(",")
      }
    }
  }
}

///|
/// Expand `{param}` placeholders in an OpenAPI path template.
/// Scalar values in `params` are percent-encoded; `"."` and `".."` are encoded
/// as `"%2E"` and `"%2E%2E"` so attacker-controlled path parameters can never
/// trigger dot-segment path traversal in `join_url`.
/// Pass pre-encoded style values (from `format_path_array`/`format_path_object`)
/// via `pre_encoded` so delimiters (`,`, `.`, `;`, `=`) are preserved.
pub fn expand_path(
  template : String,
  params : Array[(String, String)],
  pre_encoded~ : Array[(String, String)] = [],
) -> String raise EncodingError {
  let encoded_map : Map[String, String] = Map([])
  for entry in params {
    let (k, v) = entry
    encoded_map[k] = if v == "." {
      "%2E"
    } else if v == ".." {
      "%2E%2E"
    } else {
      percent_encode(v)
    }
  }
  for entry in pre_encoded {
    let (k, v) = entry
    encoded_map[k] = if v == "." {
      "%2E"
    } else if v == ".." {
      "%2E%2E"
    } else {
      v
    }
  }
  let chars : Array[Char] = []
  for ch in template {
    chars.push(ch)
  }
  let out = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '{' {
      let mut j = i + 1
      let name_buf = StringBuilder()
      while j < chars.length() && chars[j] != '}' {
        if chars[j] == '{' {
          raise InvalidValue("nested '{' in path template: \"\{template}\"")
        }
        name_buf.write_char(chars[j])
        j += 1
      }
      if j >= chars.length() {
        raise InvalidValue("unclosed '{' in path template: \"\{template}\"")
      }
      let param_name = name_buf.to_string()
      if param_name == "" {
        raise InvalidValue(
          "empty '{}' placeholder in path template: \"\{template}\"",
        )
      }
      match encoded_map.get(param_name) {
        Some(val) => out.write_string(val)
        None => raise MissingPathParam(param_name)
      }
      i = j + 1
    } else if chars[i] == '}' {
      raise InvalidValue("unmatched '}' in path template: \"\{template}\"")
    } else {
      out.write_char(chars[i])
      i += 1
    }
  }
  out.to_string()
}

///|
/// Split `s` into `(path_part, query_part, fragment_part)` without leading `?`/`#`.
fn split_url_parts(s : String) -> (String, String, String) {
  let (before_frag, frag) = match s.find("#") {
    Some(idx) => (s[:idx].to_owned(), s[idx + 1:].to_owned())
    None => (s, "")
  }
  let (path_part, query_part) = match before_frag.find("?") {
    Some(idx) =>
      (before_frag[:idx].to_owned(), before_frag[idx + 1:].to_owned())
    None => (before_frag, "")
  }
  (path_part, query_part, frag)
}

///|
/// Normalize `.` and `..` path segments per RFC 3986 §5.2.4 via
/// `moonbitstack/moonurl`.
fn remove_dot_segments(path : String) -> String {
  @moonurl.remove_dots(path)
}

///|
/// Normalize dot segments in the path component of a URL (leaving scheme +
/// authority — including protocol-relative `//authority/path` — untouched).
fn normalize_url_path(url : String) -> String {
  match url.find("://") {
    Some(scheme_end) => {
      let after_scheme = url[scheme_end + 3:].to_owned()
      match after_scheme.find("/") {
        Some(slash_idx) => {
          let prefix = url[:scheme_end + 3 + slash_idx].to_owned()
          let path_part = after_scheme[slash_idx:].to_owned()
          prefix + remove_dot_segments(path_part)
        }
        None => url
      }
    }
    None =>
      if url.has_prefix("//") {
        let after_slashes = url[2:].to_owned()
        match after_slashes.find("/") {
          Some(slash_idx) => {
            let prefix = url[:2 + slash_idx].to_owned()
            let path_part = after_slashes[slash_idx:].to_owned()
            prefix + remove_dot_segments(path_part)
          }
          None => url
        }
      } else {
        remove_dot_segments(url)
      }
  }
}

///|
/// Join `base_url`, `path`, and an optional query string cleanly:
/// - Preserves base path prefixes (`https://api.example.com/v1` + `/items` ->
///   `https://api.example.com/v1/items`).
/// - Normalizes `.` and `..` dot segments per RFC 3986 §5.2.4.
/// - Avoids double slashes between `base_url` and `path`, without eating `://`.
/// - Merges queries from `base_url`, `path`, and `query` in order and keeps any
///   `#fragment` at the end.
pub fn join_url(
  base_url : String,
  path : String,
  query~ : String = "",
) -> String {
  let (base_raw, base_query, base_frag) = split_url_parts(base_url)
  let (rel_raw, rel_query, rel_frag) = split_url_parts(path)

  // Determine the minimum prefix length we must not strip slashes from
  // (e.g. preserve `https://` or root `/`).
  let min_base_len = match base_raw.find("://") {
    Some(idx) => idx + 3
    None => if base_raw == "/" { 1 } else { 0 }
  }
  let mut base = base_raw
  while base.length() > min_base_len && base.has_suffix("/") {
    base = base[0:base.length() - 1].to_owned()
  }
  let mut rel = rel_raw
  while rel.has_prefix("/") {
    rel = rel[1:].to_owned()
  }
  let raw_joined = if rel == "" {
    if base == "" && rel_raw.has_prefix("/") {
      "/"
    } else {
      base
    }
  } else if base == "" {
    "/" + rel
  } else if base.has_suffix("/") {
    base + rel
  } else {
    base + "/" + rel
  }
  let joined = normalize_url_path(raw_joined)

  let (raw_q, q_frag) = match query.find("#") {
    Some(idx) => (query[:idx].to_owned(), query[idx + 1:].to_owned())
    None => (query, "")
  }
  let clean_query = if raw_q.has_prefix("?") {
    raw_q[1:].to_owned()
  } else {
    raw_q
  }
  let queries : Array[String] = []
  if base_query != "" {
    queries.push(base_query)
  }
  if rel_query != "" {
    queries.push(rel_query)
  }
  if clean_query != "" {
    queries.push(clean_query)
  }
  let with_query = if queries.is_empty() {
    joined
  } else {
    joined + "?" + queries.join("&")
  }
  let frag = if q_frag != "" {
    q_frag
  } else if rel_frag != "" {
    rel_frag
  } else {
    base_frag
  }
  if frag == "" {
    with_query
  } else {
    with_query + "#" + frag
  }
}
