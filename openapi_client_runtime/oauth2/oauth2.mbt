// OAuth 2.0 (RFC 6749) token flows and PKCE (RFC 7636) helpers over
// `@runtime.Transport` (plan 7.3).

///|
/// Errors returned by OAuth 2.0 token exchange, refresh, and PKCE helpers.
#derive(Debug, Eq)
pub(all) suberror OAuth2Error {
  /// Underlying HTTP transport error.
  Transport(@runtime.TransportError)
  /// Non-2xx OAuth 2.0 error response from the token endpoint (`error`, `error_description`).
  TokenEndpoint(
    status~ : Int32,
    error~ : String,
    description~ : String,
    body~ : String,
  )
  /// Failed to decode the token response JSON payload.
  Decode(String)
  /// Invalid OAuth 2.0 or PKCE configuration parameter (e.g. non-RFC-7636 verifier).
  InvalidConfig(String)
}

///|
#derive(Debug)
priv struct RedactedTokenResponse {
  access_token : String
  token_type : String
  expires_in : Int64?
  refresh_token : String?
  scope : String?
}

///|
/// Standard RFC 6749 §5.1 access token response.
/// `Debug` redacts `access_token` and `refresh_token`.
#derive(Eq)
pub(all) struct TokenResponse {
  access_token : String
  token_type : String
  expires_in : Int64?
  refresh_token : String?
  scope : String?
}

///|
pub impl @debug.Debug for TokenResponse with fn to_repr(self) {
  let r : RedactedTokenResponse = {
    access_token: "<redacted>",
    token_type: self.token_type,
    expires_in: self.expires_in,
    refresh_token: match self.refresh_token {
      Some(_) => Some("<redacted>")
      None => None
    },
    scope: self.scope,
  }
  @debug.Repr(r)
}

///|
pub impl @cjson.FromJson for TokenResponse with fn from_json(json, path) {
  let r = @rjson.JsonReader::new(json, path)
  let access_token = r.req_field("access_token", fr => fr.read_string())
  let token_type = r
    .opt_field_as("token_type", fr => fr.read_string())
    .unwrap_or("Bearer")
  let expires_in = r.opt_field_as("expires_in", fr => {
    let v = fr.read_int64()
    if v < 0L {
      raise fr.error("expires_in must be non-negative")
    }
    v
  })
  let refresh_token = r.opt_field_as("refresh_token", fr => fr.read_string())
  let scope = r.opt_field_as("scope", fr => fr.read_string())
  { access_token, token_type, expires_in, refresh_token, scope, }
}

///|
pub impl @cjson.ToJson for TokenResponse with fn to_json(self) {
  let obj = @rjson.ObjectBuilder::new()
    .field("access_token", @rjson.write_string(self.access_token))
    .field("token_type", @rjson.write_string(self.token_type))
  let _ = obj.opt_field(
    "expires_in",
    match self.expires_in {
      Some(v) => Some(@rjson.write_int64(v))
      None => None
    },
  )
  let _ = obj.opt_field(
    "refresh_token",
    match self.refresh_token {
      Some(v) => Some(@rjson.write_string(v))
      None => None
    },
  )
  let _ = obj.opt_field(
    "scope",
    match self.scope {
      Some(v) => Some(@rjson.write_string(v))
      None => None
    },
  )
  obj.build()
}

///|
pub extend TokenResponse with @cjson.ToJson::{to_json}

///|
#derive(Debug)
priv struct RedactedPkceChallenge {
  code_verifier : String
  code_challenge : String
  code_challenge_method : String
}

///|
/// PKCE (RFC 7636) verifier + challenge pair.
/// `Debug` redacts `code_verifier`.
#derive(Eq)
pub(all) struct PkceChallenge {
  code_verifier : String
  code_challenge : String
  code_challenge_method : String
}

///|
pub impl @debug.Debug for PkceChallenge with fn to_repr(self) {
  let r : RedactedPkceChallenge = {
    code_verifier: "<redacted>",
    code_challenge: self.code_challenge,
    code_challenge_method: self.code_challenge_method,
  }
  @debug.Repr(r)
}

///|
/// Validate an RFC 7636 §4.1 PKCE `code_verifier` (43..=128 characters from
/// `[A-Za-z0-9\-._~]`).
pub fn is_valid_pkce_verifier(verifier : String) -> Bool {
  let len = verifier.length()
  if len < 43 || len > 128 {
    return false
  }
  for i in 0..<len {
    let c = verifier.code_unit_at(i).to_int()
    let ok = (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      (c >= 0x30 && c <= 0x39) ||
      c == 0x2D ||
      c == 0x2E ||
      c == 0x5F ||
      c == 0x7E
    if !ok {
      return false
    }
  }
  true
}

///|
/// Compute a validated RFC 7636 `S256` PKCE challenge, raising
/// `OAuth2Error::InvalidConfig` if `verifier` violates RFC 7636 §4.1.
pub fn pkce_s256_validated(
  verifier : String,
) -> PkceChallenge raise OAuth2Error {
  if !is_valid_pkce_verifier(verifier) {
    raise OAuth2Error::InvalidConfig(
      "PKCE code_verifier must be 43..=128 RFC 7636 unreserved ASCII characters",
    )
  }
  pkce_s256_from_verifier(verifier)
}

///|
fn base64url_no_pad(data : Bytes) -> String {
  let b64 = @rjson.base64_encode(data)
  let buf = StringBuilder()
  for ch in b64 {
    if ch == '+' {
      buf.write_char('-')
    } else if ch == '/' {
      buf.write_char('_')
    } else if ch == '=' {
      continue
    } else {
      buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
/// Compute an RFC 7636 `S256` PKCE challenge (`BASE64URL-ENCODE(SHA256(ASCII(verifier)))`).
pub fn pkce_s256_from_verifier(verifier : String) -> PkceChallenge {
  let raw = @runtime.utf8_encode(verifier)
  let digest_arr = @crypto.sha256(raw)
  let digest = Bytes::from_array(digest_arr)
  {
    code_verifier: verifier,
    code_challenge: base64url_no_pad(digest),
    code_challenge_method: "S256",
  }
}

///|
/// Construct a `plain` PKCE challenge (prefer `pkce_s256_from_verifier`).
pub fn pkce_plain(verifier : String) -> PkceChallenge {
  {
    code_verifier: verifier,
    code_challenge: verifier,
    code_challenge_method: "plain",
  }
}

///|
/// Build an OAuth 2.0 Authorization Code (or Implicit) authorization URL
/// with optional `redirect_uri`, `scopes`, `state`, and `pkce` challenge.
pub fn build_authorization_url(
  authorization_url~ : String,
  client_id~ : String,
  response_type~ : String = "code",
  redirect_uri? : String,
  scopes? : Array[String],
  state? : String,
  pkce? : PkceChallenge,
) -> String {
  let qb = @encoding.QueryBuilder::new()
  let _ = qb.add_scalar("response_type", response_type)
  let _ = qb.add_scalar("client_id", client_id)
  let _ = qb.add_opt_scalar("redirect_uri", redirect_uri)
  match scopes {
    Some(sc) if !sc.is_empty() => {
      let _ = qb.add_scalar("scope", sc.join(" "))
    }
    _ => ()
  }
  let _ = qb.add_opt_scalar("state", state)
  match pkce {
    Some(p) => {
      let _ = qb.add_scalar("code_challenge", p.code_challenge)
      let _ = qb.add_scalar("code_challenge_method", p.code_challenge_method)
    }
    None => ()
  }
  let query = qb.build()
  if query.is_empty() {
    authorization_url
  } else {
    let (base, frag) = match authorization_url.find("#") {
      Some(idx) =>
        (authorization_url[:idx].to_owned(), authorization_url[idx:].to_owned())
      None => (authorization_url, "")
    }
    let sep = if base.has_suffix("?") || base.has_suffix("&") {
      ""
    } else if base.contains("?") {
      "&"
    } else {
      "?"
    }
    base + sep + query + frag
  }
}

///|
async fn[T : @runtime.Transport] post_token_form(
  transport : T,
  token_url : String,
  form : @encoding.FormUrlEncodedBuilder,
  basic_auth~ : (String, String)? = None,
) -> TokenResponse raise OAuth2Error {
  match @runtime.split_absolute_url(token_url) {
    Some((scheme, _, _, has_frag)) if (scheme == "https" || scheme == "http") &&
      !has_frag => ()
    _ =>
      raise OAuth2Error::InvalidConfig(
        "invalid OAuth2 token_url (expected absolute http/https URL without fragment): \"\{token_url}\"",
      )
  }
  let (ct, body) = form.build()
  let req = @runtime.Request::new(http_method="POST", url=token_url)
    .with_header("Accept", "application/json")
    .with_body(content_type=ct, body~)
  match basic_auth {
    Some((id, secret)) => {
      // RFC 6749 §2.3.1: client_id and client_secret MUST be
      // application/x-www-form-urlencoded before joining with ':' and base64.
      let enc_id = @encoding.form_urlencoded_encode(id)
      let enc_secret = @encoding.form_urlencoded_encode(secret)
      let creds = @rjson.base64_encode(
        @runtime.utf8_encode("\{enc_id}:\{enc_secret}"),
      )
      let _ = req.with_header("Authorization", "Basic " + creds)
    }
    None => ()
  }
  let resp = transport.send(req) catch { e => raise OAuth2Error::Transport(e) }
  let status = resp.status()
  if status < 200 || status >= 300 {
    let text = resp.text()
    let mut err_code = ""
    let mut err_desc = ""
    let parsed : @cjson.Json? = Some(resp.json()) catch { _ => None }
    match parsed {
      Some(@cjson.Json::Object(map)) => {
        match map.get("error") {
          Some(@cjson.Json::String(s)) => err_code = s
          _ => ()
        }
        match map.get("error_description") {
          Some(@cjson.Json::String(s)) => err_desc = s
          _ => ()
        }
      }
      _ => ()
    }
    raise OAuth2Error::TokenEndpoint(
      status~,
      error=err_code,
      description=err_desc,
      body=text,
    )
  }
  let json = resp.json() catch { e => raise OAuth2Error::Decode(e.to_string()) }
  let ctx = @rjson.JsonReader::root(json).context()
  @cjson.FromJson::from_json(json, ctx) catch {
    e => raise OAuth2Error::Decode(e.to_string())
  }
}

///|
/// RFC 6749 §4.4 Client Credentials Grant.
pub async fn[T : @runtime.Transport] request_client_credentials(
  transport : T,
  token_url~ : String,
  client_id~ : String,
  client_secret~ : String,
  scopes? : Array[String],
  use_basic_auth~ : Bool = true,
) -> TokenResponse raise OAuth2Error {
  let form = @encoding.FormUrlEncodedBuilder::new()
  let _ = form.add("grant_type", "client_credentials")
  match scopes {
    Some(sc) if !sc.is_empty() => {
      let _ = form.add("scope", sc.join(" "))
    }
    _ => ()
  }
  let basic_auth = if use_basic_auth {
    Some((client_id, client_secret))
  } else {
    let _ = form.add("client_id", client_id)
    let _ = form.add("client_secret", client_secret)
    None
  }
  post_token_form(transport, token_url, form, basic_auth~)
}

///|
/// RFC 6749 §4.1.3 Authorization Code Grant (+ RFC 7636 PKCE `code_verifier`).
pub async fn[T : @runtime.Transport] exchange_authorization_code(
  transport : T,
  token_url~ : String,
  client_id~ : String,
  code~ : String,
  redirect_uri? : String,
  client_secret? : String,
  code_verifier? : String,
  use_basic_auth~ : Bool = false,
) -> TokenResponse raise OAuth2Error {
  let form = @encoding.FormUrlEncodedBuilder::new()
  let _ = form.add("grant_type", "authorization_code")
  let _ = form.add("code", code)
  let _ = form.add_opt("redirect_uri", redirect_uri)
  let _ = form.add_opt("code_verifier", code_verifier)
  let basic_auth = match (use_basic_auth, client_secret) {
    (true, Some(secret)) => Some((client_id, secret))
    _ => {
      let _ = form.add("client_id", client_id)
      let _ = form.add_opt("client_secret", client_secret)
      None
    }
  }
  post_token_form(transport, token_url, form, basic_auth~)
}

///|
/// RFC 6749 §6 Refresh Token Grant.
pub async fn[T : @runtime.Transport] refresh_access_token(
  transport : T,
  token_url~ : String,
  refresh_token~ : String,
  client_id? : String,
  client_secret? : String,
  scopes? : Array[String],
  use_basic_auth~ : Bool = false,
) -> TokenResponse raise OAuth2Error {
  let form = @encoding.FormUrlEncodedBuilder::new()
  let _ = form.add("grant_type", "refresh_token")
  let _ = form.add("refresh_token", refresh_token)
  let basic_auth = match (use_basic_auth, client_id, client_secret) {
    (true, Some(id), Some(secret)) => Some((id, secret))
    _ => {
      let _ = form.add_opt("client_id", client_id)
      let _ = form.add_opt("client_secret", client_secret)
      None
    }
  }
  match scopes {
    Some(sc) if !sc.is_empty() => {
      let _ = form.add("scope", sc.join(" "))
    }
    _ => ()
  }
  post_token_form(transport, token_url, form, basic_auth~)
}

///|
/// RFC 6749 §4.3 Resource Owner Password Credentials Grant.
pub async fn[T : @runtime.Transport] request_password_token(
  transport : T,
  token_url~ : String,
  username~ : String,
  password~ : String,
  client_id? : String,
  client_secret? : String,
  scopes? : Array[String],
  use_basic_auth~ : Bool = false,
) -> TokenResponse raise OAuth2Error {
  let form = @encoding.FormUrlEncodedBuilder::new()
  let _ = form.add("grant_type", "password")
  let _ = form.add("username", username)
  let _ = form.add("password", password)
  let basic_auth = match (use_basic_auth, client_id, client_secret) {
    (true, Some(id), Some(secret)) => Some((id, secret))
    _ => {
      let _ = form.add_opt("client_id", client_id)
      let _ = form.add_opt("client_secret", client_secret)
      None
    }
  }
  match scopes {
    Some(sc) if !sc.is_empty() => {
      let _ = form.add("scope", sc.join(" "))
    }
    _ => ()
  }
  post_token_form(transport, token_url, form, basic_auth~)
}
