// RFC 7578 / RFC 2046 `multipart/form-data` builder and parser backed by
// `moonbitstack/moonmime`, with RFC 9110 header sanitization, WHATWG
// Content-Disposition escaping, and RFC 5987 `filename*` support.

///|
priv struct MultipartPart {
  name : String
  filename : String?
  content_type : String?
  extra_headers : Array[(String, String)]
  data : Bytes
}

///|
/// A parsed multipart/form-data part returned by `parse_multipart`.
#derive(Debug, Eq)
pub(all) struct DecodedPart {
  name : String
  filename : String?
  content_type : String?
  headers : Array[(String, String)]
  data : Bytes
}

///|
/// Builds a `multipart/form-data` payload and its matching `Content-Type`
/// header value (`multipart/form-data; boundary=...`) via `moonbitstack/moonmime`.
pub struct MultipartBuilder {
  priv custom_boundary : String?
  priv parts : Array[MultipartPart]
}

///|
fn is_safe_boundary_char(ch : Char) -> Bool {
  (ch >= 'A' && ch <= 'Z') ||
  (ch >= 'a' && ch <= 'z') ||
  (ch >= '0' && ch <= '9') ||
  ch == '-' ||
  ch == '_'
}

///|
/// Sanitize a caller-supplied boundary into safe RFC 2046 `bcharsnospace`
/// tokens (`[A-Za-z0-9_-]`) capped at 55 chars so collision suffixes always
/// stay within RFC 2046 §5.1.1's 70-character limit.
fn sanitize_boundary(s : String) -> String {
  let out = StringBuilder()
  let mut count = 0
  for ch in s {
    if is_safe_boundary_char(ch) {
      out.write_char(ch)
      count += 1
      if count >= 55 {
        break
      }
    }
  }
  out.to_string()
}

///|
pub fn MultipartBuilder::new(boundary? : String) -> MultipartBuilder {
  let custom_boundary = match boundary {
    Some(b) => {
      let clean = sanitize_boundary(b)
      if clean.is_empty() {
        None
      } else {
        Some(clean)
      }
    }
    None => None
  }
  { custom_boundary, parts: [], }
}

///|
/// Strip disallowed characters outside RFC 9110 §5.5 printable ASCII
/// (`0x20..=0x7E`) and HTAB (`0x09`).
fn sanitize_mime_header_value(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    let code = ch.to_int()
    if code == 0x09 || (code >= 0x20 && code <= 0x7E) {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// Escape a quoted parameter value inside `Content-Disposition` per WHATWG
/// Fetch / HTML §4.10.21.8 (`\r` -> `%0D`, `\n` -> `%0A`, `"` -> `%22`; drop
/// other ASCII CTLs so header injection is impossible).
fn escape_disposition_quoted(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    let code = ch.to_int()
    if ch == '\r' {
      out.write_string("%0D")
    } else if ch == '\n' {
      out.write_string("%0A")
    } else if ch == '"' {
      out.write_string("%22")
    } else if ch == '\\' {
      out.write_string("%5C")
    } else if code < 0x20 || code == 0x7F {
      continue
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn strip_control_chars(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    let code = ch.to_int()
    if code >= 0x20 && code != 0x7F {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn has_non_ascii(s : String) -> Bool {
  for ch in s {
    if ch.to_int() > 0x7E {
      return true
    }
  }
  false
}

///|
/// Format `filename="..."` plus RFC 5987 `filename*=UTF-8''...` when `fname`
/// contains non-ASCII characters (for broad RFC 7578 / RFC 6266 interop).
/// Control characters (`< 0x20`, `0x7F`) are stripped before formatting so
/// they cannot be re-injected via `filename*`.
fn format_filename_params(fname : String) -> String {
  let clean = strip_control_chars(fname)
  let ascii_fallback = StringBuilder()
  for ch in clean {
    let code = ch.to_int()
    if ch == '"' {
      ascii_fallback.write_string("%22")
    } else if ch == '\\' {
      ascii_fallback.write_string("%5C")
    } else if code > 0x7E {
      ascii_fallback.write_char('_')
    } else {
      ascii_fallback.write_char(ch)
    }
  }
  let quoted = "filename=\"\{ascii_fallback.to_string()}\""
  if has_non_ascii(clean) {
    "\{quoted}; filename*=UTF-8''\{percent_encode(clean)}"
  } else {
    quoted
  }
}

///|
/// Add a general multipart part with optional filename, content-type, and
/// custom per-part headers (OpenAPI `encoding.<part>.headers`).
pub fn MultipartBuilder::add_part(
  self : MultipartBuilder,
  name~ : String,
  filename? : String,
  content_type? : String,
  headers~ : Array[(String, String)] = [],
  data~ : Bytes,
) -> MultipartBuilder {
  self.parts.push({
    name,
    filename,
    content_type,
    extra_headers: headers.copy(),
    data,
  })
  self
}

///|
/// Add a UTF-8 text form field.
pub fn MultipartBuilder::add_text(
  self : MultipartBuilder,
  name~ : String,
  value~ : String,
  headers~ : Array[(String, String)] = [],
) -> MultipartBuilder {
  self.add_part(name~, headers~, data=@runtime.utf8_encode(value))
}

///|
/// Add a JSON form field (`Content-Type: application/json`).
pub fn MultipartBuilder::add_json(
  self : MultipartBuilder,
  name~ : String,
  json~ : @cjson.Json,
  headers~ : Array[(String, String)] = [],
) -> MultipartBuilder {
  self.add_part(
    name~,
    content_type="application/json",
    headers~,
    data=@runtime.utf8_encode(json.stringify()),
  )
}

///|
/// Add a binary file part (`Content-Type: application/octet-stream` by default).
pub fn MultipartBuilder::add_binary(
  self : MultipartBuilder,
  name~ : String,
  filename? : String,
  content_type~ : String = "application/octet-stream",
  headers~ : Array[(String, String)] = [],
  data~ : Bytes,
) -> MultipartBuilder {
  self.add_part(name~, filename?, content_type~, headers~, data~)
}

///|
fn MultipartPart::to_moonmime_part(self : MultipartPart) -> @moonmime.Part {
  let disp_name = escape_disposition_quoted(self.name)
  let disp = match self.filename {
    Some(fname) =>
      "form-data; name=\"\{disp_name}\"; \{format_filename_params(fname)}"
    None => "form-data; name=\"\{disp_name}\""
  }
  let headers : Array[(String, String)] = [("content-disposition", disp)]
  match self.content_type {
    Some(ct) => {
      let safe_ct = sanitize_mime_header_value(ct)
      if !safe_ct.is_empty() {
        headers.push(("content-type", safe_ct))
      }
    }
    None => ()
  }
  for pair in self.extra_headers {
    let (hname, hval) = pair
    let lower = hname.to_lower()
    if lower == "content-disposition" || lower == "content-type" {
      continue
    }
    if @runtime.is_valid_http_token(hname) {
      headers.push((hname, sanitize_mime_header_value(hval)))
    }
  }
  { headers, body: self.data, }
}

///|
/// Serialize all parts into `(content_type_header, body_bytes)` using
/// `moonbitstack/moonmime` for RFC 2046 / RFC 7578 framing and boundary
/// collision avoidance.
pub fn MultipartBuilder::build(self : MultipartBuilder) -> (String, Bytes) {
  let mime_parts : Array[@moonmime.Part] = self.parts.map(p => {
    p.to_moonmime_part()
  })
  let mp : @moonmime.Multipart = match self.custom_boundary {
    Some(base) => {
      // Bound retry attempts and keep candidate length <= 70 (RFC 2046 §5.1.1)
      // so custom boundaries can never loop infinitely.
      let mut built : @moonmime.Multipart? = None
      let mut suffix : Int32 = 0
      while built is None && suffix < 64 {
        let candidate = if suffix == 0 {
          base
        } else {
          let tag = "_" + suffix.to_string()
          let max_base = 70 - tag.length()
          let prefix = if base.length() > max_base {
            base[:max_base].to_owned()
          } else {
            base
          }
          prefix + tag
        }
        let attempt = Ok(
          @moonmime.Multipart::new(
            mime_parts,
            boundary=candidate[:],
            kind=@moonmime.FormData,
          ),
        ) catch {
          _ => Err(())
        }
        match attempt {
          Ok(m) => built = Some(m)
          Err(_) => suffix += 1
        }
      }
      match built {
        Some(m) => m
        None =>
          @moonmime.Multipart::new(mime_parts, kind=@moonmime.FormData) catch {
            _ => abort("multipart encoding failed unexpectedly")
          }
      }
    }
    None =>
      @moonmime.Multipart::new(mime_parts, kind=@moonmime.FormData) catch {
        _ => abort("multipart encoding failed unexpectedly")
      }
  }
  (mp.content_type(), mp.body)
}

///|
/// Parse a `multipart/form-data` payload given its `Content-Type` header via
/// `moonbitstack/moonmime` (RFC 7578 / RFC 2046 / RFC 6266).
/// Defaults to `strict=true` (rejecting truncated/malformed bodies) and a
/// 64 MiB per-part size limit suitable for binary component payloads.
pub fn parse_multipart(
  body : Bytes,
  content_type : String,
  strict~ : Bool = true,
  max_parts~ : Int32 = 1000,
  max_part_size~ : Int32 = 67108864,
) -> Array[DecodedPart] raise EncodingError {
  let mt = match @moonmime.MediaType::parse(content_type[:]) {
    Some(m) => m
    None =>
      raise InvalidValue("invalid multipart Content-Type: \{content_type}")
  }
  if mt.type_() != "multipart" {
    raise InvalidValue("expected multipart/* Content-Type, got \{mt.essence}")
  }
  let boundary = match mt.param("boundary") {
    Some(b) if !b.is_empty() => b
    _ => raise InvalidValue("missing boundary parameter in Content-Type")
  }
  let limits = @moonmime.Limits::new(parts=max_parts, part_size=max_part_size)
  let raw_parts = @moonmime.multipart(body[:], boundary[:], limits~, strict~) catch {
    e => raise InvalidValue("multipart parse failed: " + @debug.to_string(e))
  }
  let out : Array[DecodedPart] = []
  for p in raw_parts {
    let disp = p.disposition()
    let name = match disp {
      Some(d) => d.param("name").unwrap_or("")
      None => ""
    }
    let filename = match disp {
      Some(d) => d.filename()
      None => None
    }
    let ct = p.header("content-type")
    out.push({
      name,
      filename,
      content_type: ct,
      headers: p.headers,
      data: p.body,
    })
  }
  out
}
