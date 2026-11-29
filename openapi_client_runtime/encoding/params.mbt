// OpenAPI 3.0 query, header, cookie, and scalar parameter serialization.

///|
#derive(Debug, Eq)
pub(all) enum QueryStyle {
  Form
  SpaceDelimited
  PipeDelimited
  DeepObject
}

///|
/// Accumulates OpenAPI query parameters in deterministic insertion order.
pub struct QueryBuilder {
  priv parts : Array[String]
}

///|
pub fn QueryBuilder::new() -> QueryBuilder {
  { parts: [], }
}

///|
pub fn QueryBuilder::is_empty(self : QueryBuilder) -> Bool {
  self.parts.is_empty()
}

///|
/// Add a single scalar query parameter (`name=value`, both percent-encoded).
pub fn QueryBuilder::add_scalar(
  self : QueryBuilder,
  name : String,
  value : String,
) -> QueryBuilder {
  self.parts.push(percent_encode(name) + "=" + percent_encode(value))
  self
}

///|
/// Add an optional scalar query parameter (`None` is omitted).
pub fn QueryBuilder::add_opt_scalar(
  self : QueryBuilder,
  name : String,
  value : String?,
) -> QueryBuilder {
  match value {
    Some(v) => self.add_scalar(name, v)
    None => self
  }
}

///|
/// Add an array query parameter using OpenAPI 3.0 `style` + `explode`.
pub fn QueryBuilder::add_array(
  self : QueryBuilder,
  name : String,
  values : Array[String],
  style~ : QueryStyle = Form,
  explode~ : Bool = true,
) -> QueryBuilder {
  if values.is_empty() {
    return self
  }
  let enc_name = percent_encode(name)
  if explode {
    for v in values {
      self.parts.push(enc_name + "=" + percent_encode(v))
    }
  } else {
    let sep = match style {
      Form => ","
      SpaceDelimited => "%20"
      PipeDelimited => "%7C"
      DeepObject => ","
    }
    let encoded = values.map(percent_encode).join(sep)
    self.parts.push(enc_name + "=" + encoded)
  }
  self
}

///|
/// Add an optional array query parameter (`None` is omitted).
pub fn QueryBuilder::add_opt_array(
  self : QueryBuilder,
  name : String,
  values : Array[String]?,
  style~ : QueryStyle = Form,
  explode~ : Bool = true,
) -> QueryBuilder {
  match values {
    Some(vs) => self.add_array(name, vs, style~, explode~)
    None => self
  }
}

///|
/// Add an object query parameter (`entries` in deterministic order) using
/// OpenAPI 3.0 `style` (`Form` or `DeepObject`) + `explode`.
pub fn QueryBuilder::add_object(
  self : QueryBuilder,
  name : String,
  entries : Array[(String, String)],
  style~ : QueryStyle = Form,
  explode~ : Bool = true,
) -> QueryBuilder {
  if entries.is_empty() {
    return self
  }
  let enc_name = percent_encode(name)
  match style {
    DeepObject =>
      for entry in entries {
        let (k, v) = entry
        self.parts.push(
          enc_name + "[" + percent_encode(k) + "]=" + percent_encode(v),
        )
      }
    Form | SpaceDelimited | PipeDelimited =>
      if explode {
        for entry in entries {
          let (k, v) = entry
          self.parts.push(percent_encode(k) + "=" + percent_encode(v))
        }
      } else {
        let sep = match style {
          SpaceDelimited => "%20"
          PipeDelimited => "%7C"
          _ => ","
        }
        let flat : Array[String] = []
        for entry in entries {
          let (k, v) = entry
          flat.push(percent_encode(k))
          flat.push(percent_encode(v))
        }
        self.parts.push(enc_name + "=" + flat.join(sep))
      }
  }
  self
}

///|
/// Render the query string without a leading `?`.
pub fn QueryBuilder::build(self : QueryBuilder) -> String {
  self.parts.join("&")
}

///|
/// Strip disallowed characters outside RFC 9110 §5.5 printable ASCII
/// (`0x20..=0x7E`) and HTAB (`0x09`).
fn clean_header_part(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    let c = ch.to_int()
    if c == 0x09 || (c >= 0x20 && c <= 0x7E) {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn is_http_tchar_byte(b : Byte) -> Bool {
  let n = b.to_int()
  // RFC 9110 §5.6.2 tchar (used by RFC 6265 §4.1.1 cookie-name = token).
  (n >= 0x30 && n <= 0x39) ||
  (n >= 0x41 && n <= 0x5A) ||
  (n >= 0x61 && n <= 0x7A) ||
  n == 0x21 || // !
  n == 0x23 || // #
  n == 0x24 || // $
  n == 0x25 || // %
  n == 0x26 || // &
  n == 0x27 || // '
  n == 0x2A || // *
  n == 0x2B || // +
  n == 0x2D || // -
  n == 0x2E || // .
  n == 0x5E || // ^
  n == 0x5F || // _
  n == 0x60 || // `
  n == 0x7C || // |
  n == 0x7E // ~
}

///|
/// Sanitize a cookie name per RFC 6265 §4.1.1 (`cookie-name = token` / RFC 9110
/// `tchar`): drops ASCII CTLs and percent-encodes any non-`tchar` byte (such as
/// `=`, `;`, `,`, whitespace, and HTTP separators).
fn clean_cookie_name(s : String) -> String {
  let bytes = @runtime.utf8_encode(s)
  let out = StringBuilder()
  for b in bytes {
    let n = b.to_int()
    if n < 0x20 || n == 0x7F {
      continue
    } else if is_http_tchar_byte(b) {
      out.write_char(n.unsafe_to_char())
    } else {
      out.write_char('%')
      out.write_char(hex_upper((n >> 4) & 0xF))
      out.write_char(hex_upper(n & 0xF))
    }
  }
  out.to_string()
}

///|
fn is_rfc6265_cookie_octet(b : Byte) -> Bool {
  let n = b.to_int()
  // RFC 6265 §4.1.1: %x21 / %x23-2B / %x2D-3A / %x3C-5B / %x5D-7E
  // (excludes CTLs, SP, DQUOTE, comma, semicolon, backslash, non-ASCII).
  n == 0x21 ||
  (n >= 0x23 && n <= 0x2B) ||
  (n >= 0x2D && n <= 0x3A) ||
  (n >= 0x3C && n <= 0x5B) ||
  (n >= 0x5D && n <= 0x7E)
}

///|
/// Sanitize a cookie value per RFC 6265 §4.1.1: drops ASCII CTLs and
/// percent-encodes any byte outside `cookie-octet` (whitespace, `"`, `,`, `;`,
/// `\`, and non-ASCII UTF-8 bytes) so cookie injection is impossible.
fn clean_cookie_part(s : String) -> String {
  let bytes = @runtime.utf8_encode(s)
  let out = StringBuilder()
  for b in bytes {
    let n = b.to_int()
    if n < 0x20 || n == 0x7F {
      continue
    } else if is_rfc6265_cookie_octet(b) {
      out.write_char(n.unsafe_to_char())
    } else {
      out.write_char('%')
      out.write_char(hex_upper((n >> 4) & 0xF))
      out.write_char(hex_upper(n & 0xF))
    }
  }
  out.to_string()
}

///|
/// Encode a string according to WHATWG URL §5.1 `application/x-www-form-urlencoded`
/// via `moonbitstack/moonurl` (`A-Z`, `a-z`, `0-9`, `*`, `-`, `.`, `_` literal;
/// space as `+`; all other bytes including `~` as `%XX`).
pub fn form_urlencoded_encode(text : String) -> String {
  let encoded = @moonurl.Query::new(pairs=[("", text)]).encode()
  encoded[1:].to_owned()
}

///|
/// Builder for `application/x-www-form-urlencoded` request bodies (WHATWG URL §5.1)
/// backed by `moonbitstack/moonurl.Query`.
pub struct FormUrlEncodedBuilder {
  priv query : @moonurl.Query
}

///|
pub fn FormUrlEncodedBuilder::new() -> FormUrlEncodedBuilder {
  { query: @moonurl.Query::new(), }
}

///|
pub fn FormUrlEncodedBuilder::add(
  self : FormUrlEncodedBuilder,
  name : String,
  value : String,
) -> FormUrlEncodedBuilder {
  self.query.add(name, value)
  self
}

///|
pub fn FormUrlEncodedBuilder::add_opt(
  self : FormUrlEncodedBuilder,
  name : String,
  value : String?,
) -> FormUrlEncodedBuilder {
  match value {
    Some(v) => self.add(name, v)
    None => self
  }
}

///|
pub fn FormUrlEncodedBuilder::build(
  self : FormUrlEncodedBuilder,
) -> (String, Bytes) {
  (
    "application/x-www-form-urlencoded",
    @runtime.utf8_encode(self.query.encode()),
  )
}

///|
/// Format a `simple`-style header array (`v1,v2`).
pub fn format_header_array(
  values : Array[String],
  explode~ : Bool = false,
) -> String {
  ignore(explode)
  values.map(clean_header_part).join(",")
}

///|
/// Format a `simple`-style header object (`k1,v1,k2,v2` or `k1=v1,k2=v2`).
pub fn format_header_object(
  entries : Array[(String, String)],
  explode~ : Bool = false,
) -> String {
  let parts : Array[String] = []
  for entry in entries {
    let (k, v) = entry
    let ck = clean_header_part(k)
    let cv = clean_header_part(v)
    if explode {
      parts.push(ck + "=" + cv)
    } else {
      parts.push(ck)
      parts.push(cv)
    }
  }
  parts.join(",")
}

///|
/// Format a single cookie pair (`name=value`).
pub fn format_cookie_scalar(name : String, value : String) -> String {
  clean_cookie_name(name) + "=" + clean_cookie_part(value)
}

///|
/// Format a cookie array (`name=v1; name=v2` when `explode=true`, the OpenAPI
/// 3.0 `form` default; `name=v1,v2` when `explode=false`).
pub fn format_cookie_array(
  name : String,
  values : Array[String],
  explode~ : Bool = true,
) -> String {
  let cn = clean_cookie_name(name)
  if explode {
    let parts : Array[String] = []
    for v in values {
      parts.push(cn + "=" + clean_cookie_part(v))
    }
    parts.join("; ")
  } else {
    cn + "=" + values.map(clean_cookie_part).join(",")
  }
}

///|
/// Format a cookie object (`k1=v1; k2=v2` when `explode=true`, the OpenAPI 3.0
/// `form` default; `name=k1,v1,k2,v2` when `explode=false`).
pub fn format_cookie_object(
  name : String,
  entries : Array[(String, String)],
  explode~ : Bool = true,
) -> String {
  if explode {
    let parts : Array[String] = []
    for entry in entries {
      let (k, v) = entry
      parts.push(clean_cookie_name(k) + "=" + clean_cookie_part(v))
    }
    parts.join("; ")
  } else {
    let flat : Array[String] = []
    for entry in entries {
      let (k, v) = entry
      flat.push(clean_cookie_part(k))
      flat.push(clean_cookie_part(v))
    }
    clean_cookie_name(name) + "=" + flat.join(",")
  }
}

// --- Scalar formatters for path / query / header / cookie parameters ---

///|
pub fn format_bool(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

///|
pub fn format_int32(value : Int32) -> String {
  value.to_string()
}

///|
pub fn format_int64(value : Int64) -> String {
  value.to_string()
}

///|
pub fn format_uint32(value : UInt32) -> String {
  value.to_string()
}

///|
pub fn format_uint64(value : UInt64) -> String {
  value.to_string()
}

///|
pub fn format_int16(value : Int16) -> String {
  value.to_string()
}

///|
pub fn format_uint16(value : UInt16) -> String {
  value.to_string()
}

///|
pub fn format_byte(value : Byte) -> String {
  value.to_int().to_string()
}

///|
pub fn format_double(value : Double) -> String {
  value.to_string()
}

///|
pub fn format_char(value : Char) -> String {
  value.to_string()
}

///|
pub fn format_datetime(value : @time.ZonedDateTime) -> String {
  @rjson.rfc3339_format_utc(value)
}
