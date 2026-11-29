// Contract for `vigoo/openapi_client_runtime/oauth2` (plan 7.3).

///|
declare pub fn pkce_s256_from_verifier(verifier : String) -> PkceChallenge

///|
declare pub fn pkce_plain(verifier : String) -> PkceChallenge

///|
declare pub fn build_authorization_url(
  authorization_url~ : String,
  client_id~ : String,
  response_type~ : String = "code",
  redirect_uri? : String,
  scopes? : Array[String],
  state? : String,
  pkce? : PkceChallenge,
) -> String

///|
declare pub async fn[T : @runtime.Transport] request_client_credentials(
  transport : T,
  token_url~ : String,
  client_id~ : String,
  client_secret~ : String,
  scopes? : Array[String],
  use_basic_auth~ : Bool = true,
) -> TokenResponse raise OAuth2Error

///|
declare pub async fn[T : @runtime.Transport] exchange_authorization_code(
  transport : T,
  token_url~ : String,
  client_id~ : String,
  code~ : String,
  redirect_uri? : String,
  client_secret? : String,
  code_verifier? : String,
  use_basic_auth~ : Bool = false,
) -> TokenResponse raise OAuth2Error

///|
declare pub async fn[T : @runtime.Transport] refresh_access_token(
  transport : T,
  token_url~ : String,
  refresh_token~ : String,
  client_id? : String,
  client_secret? : String,
  scopes? : Array[String],
  use_basic_auth~ : Bool = false,
) -> TokenResponse raise OAuth2Error

///|
declare pub async fn[T : @runtime.Transport] request_password_token(
  transport : T,
  token_url~ : String,
  username~ : String,
  password~ : String,
  client_id? : String,
  client_secret? : String,
  scopes? : Array[String],
  use_basic_auth~ : Bool = false,
) -> TokenResponse raise OAuth2Error
