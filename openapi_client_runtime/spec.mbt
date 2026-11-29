// Contract for the root `openapi_client_runtime` package (sans-IO core).

///|
declare pub fn Headers::new() -> Headers

///|
declare pub fn Headers::of(pairs : Array[(String, String)]) -> Headers

///|
declare pub fn Headers::copy(self : Headers) -> Headers

///|
declare pub fn Headers::get(self : Headers, name : String) -> String?

///|
declare pub fn Headers::get_all(self : Headers, name : String) -> Array[String]

///|
declare pub fn Headers::contains(self : Headers, name : String) -> Bool

///|
declare pub fn Headers::append(
  self : Headers,
  name : String,
  value : String,
) -> Unit

///|
declare pub fn Headers::set(
  self : Headers,
  name : String,
  value : String,
) -> Unit

///|
declare pub fn Headers::remove(self : Headers, name : String) -> Unit

///|
declare pub fn Headers::entries(self : Headers) -> Array[(String, String)]

///|
declare pub fn Headers::length(self : Headers) -> Int32

///|
declare pub fn Headers::is_empty(self : Headers) -> Bool

///|
declare pub fn Request::new(http_method~ : String, url~ : String) -> Request

///|
declare pub fn Request::http_method(self : Request) -> String

///|
declare pub fn Request::url(self : Request) -> String

///|
declare pub fn Request::headers(self : Request) -> Headers

///|
declare pub fn Request::body(self : Request) -> Bytes?

///|
declare pub fn Request::with_header(
  self : Request,
  name : String,
  value : String,
) -> Request

///|
declare pub fn Request::with_body(
  self : Request,
  content_type~ : String,
  body~ : Bytes,
) -> Request

///|
declare pub fn Request::with_raw_body(self : Request, body : Bytes) -> Request

///|
declare pub fn Request::clone(self : Request) -> Request

///|
declare pub fn Request::with_json_body(
  self : Request,
  json : @json.Json,
) -> Request

///|
declare pub fn Response::new(
  status~ : Int32,
  headers~ : Headers,
  body~ : Bytes,
) -> Response

///|
declare pub fn Response::status(self : Response) -> Int32

///|
declare pub fn Response::headers(self : Response) -> Headers

///|
declare pub fn Response::body(self : Response) -> Bytes

///|
declare pub fn Response::text(self : Response) -> String

///|
declare pub fn Response::text_strict(
  self : Response,
) -> String raise @utf8.Malformed

///|
declare pub fn Response::json(self : Response) -> @json.Json raise

///|
declare pub fn utf8_encode(text : String) -> Bytes

///|
declare pub fn utf8_decode(bytes : Bytes) -> String

///|
declare pub fn utf8_decode_strict(bytes : Bytes) -> String raise @utf8.Malformed

///|
declare pub fn is_valid_http_token(token : String) -> Bool

///|
declare pub fn is_valid_header_value(value : String) -> Bool

///|
declare pub fn is_valid_authority(
  authority : String,
  allow_userinfo? : Bool,
) -> Bool

///|
declare pub fn split_absolute_url(
  url : String,
) -> (String, String, String, Bool)?
