// Unit tests for `vigoo/openapi_client_runtime/oauth2` (RFC 6749 + RFC 7636).

///|
test "PKCE S256 matches RFC 7636 Appendix B test vector" {
  // RFC 7636 Appendix B official test vector:
  let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
  let pkce = @oauth2.pkce_s256_from_verifier(verifier)
  assert_eq(pkce.code_challenge_method, "S256")
  assert_eq(pkce.code_challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

  let url = @oauth2.build_authorization_url(
    authorization_url="https://auth.example.test/authorize",
    client_id="my-app",
    redirect_uri="https://app.example.test/cb",
    scopes=["read", "write"],
    state="xyz123",
    pkce~,
  )
  assert_true(url.has_prefix("https://auth.example.test/authorize?"))
  assert_true(url.contains("response_type=code"))
  assert_true(url.contains("client_id=my-app"))
  assert_true(url.contains("scope=read%20write"))
  assert_true(url.contains("state=xyz123"))
  assert_true(
    url.contains("code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"),
  )
  assert_true(url.contains("code_challenge_method=S256"))
}

///|
async test "OAuth2 client_credentials, authorization_code, refresh_token, and error handling" {
  let mock = @testing.MockTransport::new()
  let _ = mock.push_json(
    json=@cjson.Json::object({
      "access_token": @cjson.Json::string("tok-1"),
      "token_type": @cjson.Json::string("Bearer"),
      "expires_in": @cjson.Json::number(3600.0),
      "scope": @cjson.Json::string("api:read"),
    }),
  )
  let t1 = @oauth2.request_client_credentials(
    mock,
    token_url="https://auth.example.test/token",
    client_id="cid",
    client_secret="csec",
    scopes=["api:read"],
  )
  assert_eq(t1.access_token, "tok-1")
  assert_eq(t1.expires_in, Some(3600L))
  let r1 = mock.last_request().unwrap()
  assert_eq(r1.http_method(), "POST")
  assert_true(r1.headers().get("Authorization").unwrap().has_prefix("Basic "))
  let b1 = @runtime.utf8_decode(r1.body().unwrap())
  assert_true(b1.contains("grant_type=client_credentials"))
  assert_true(b1.contains("scope=api%3Aread"))

  let _ = mock.push_json(
    json=@cjson.Json::object({
      "access_token": @cjson.Json::string("tok-2"),
      "refresh_token": @cjson.Json::string("ref-2"),
    }),
  )
  let t2 = @oauth2.exchange_authorization_code(
    mock,
    token_url="https://auth.example.test/token",
    client_id="cid",
    code="abc",
    redirect_uri="https://app.example.test/cb",
    code_verifier="verif",
  )
  assert_eq(t2.access_token, "tok-2")
  assert_eq(t2.refresh_token, Some("ref-2"))
  let b2 = @runtime.utf8_decode(mock.last_request().unwrap().body().unwrap())
  assert_true(b2.contains("grant_type=authorization_code"))
  assert_true(b2.contains("code_verifier=verif"))

  let _ = mock.push_json(
    status=400,
    json=@cjson.Json::object({
      "error": @cjson.Json::string("invalid_grant"),
      "error_description": @cjson.Json::string("expired refresh token"),
    }),
  )
  let err_res : Result[@oauth2.TokenResponse, @oauth2.OAuth2Error] = Ok(
    @oauth2.refresh_access_token(
      mock,
      token_url="https://auth.example.test/token",
      refresh_token="expired",
    ),
  ) catch {
    e => Err(e)
  }
  guard err_res
    is Err(
      @oauth2.OAuth2Error::TokenEndpoint(
        status=400,
        error="invalid_grant",
        description="expired refresh token",
        ..
      ),
    ) else {
    fail(
      "expected TokenEndpoint(invalid_grant), got \{@debug.to_string(err_res)}",
    )
  }
}
