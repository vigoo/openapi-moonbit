// Contract for `openapi_client_runtime/encoding`.

///|
declare pub fn percent_encode(text : String) -> String

///|
declare pub fn format_path_array(
  name : String,
  values : Array[String],
  style? : PathStyle,
  explode? : Bool,
) -> String

///|
declare pub fn format_path_object(
  name : String,
  entries : Array[(String, String)],
  style? : PathStyle,
  explode? : Bool,
) -> String

///|
declare pub fn expand_path(
  template : String,
  params : Array[(String, String)],
  pre_encoded? : Array[(String, String)],
) -> String raise EncodingError

///|
declare pub fn join_url(
  base_url : String,
  path : String,
  query? : String,
) -> String

///|
declare pub fn QueryBuilder::new() -> QueryBuilder

///|
declare pub fn QueryBuilder::is_empty(self : QueryBuilder) -> Bool

///|
declare pub fn QueryBuilder::add_scalar(
  self : QueryBuilder,
  name : String,
  value : String,
) -> QueryBuilder

///|
declare pub fn QueryBuilder::add_opt_scalar(
  self : QueryBuilder,
  name : String,
  value : String?,
) -> QueryBuilder

///|
declare pub fn QueryBuilder::add_array(
  self : QueryBuilder,
  name : String,
  values : Array[String],
  style? : QueryStyle,
  explode? : Bool,
) -> QueryBuilder

///|
declare pub fn QueryBuilder::add_opt_array(
  self : QueryBuilder,
  name : String,
  values : Array[String]?,
  style? : QueryStyle,
  explode? : Bool,
) -> QueryBuilder

///|
declare pub fn QueryBuilder::add_object(
  self : QueryBuilder,
  name : String,
  entries : Array[(String, String)],
  style? : QueryStyle,
  explode? : Bool,
) -> QueryBuilder

///|
declare pub fn QueryBuilder::build(self : QueryBuilder) -> String

///|
declare pub fn format_header_array(
  values : Array[String],
  explode? : Bool,
) -> String

///|
declare pub fn format_header_object(
  entries : Array[(String, String)],
  explode? : Bool,
) -> String

///|
declare pub fn format_cookie_scalar(name : String, value : String) -> String

///|
declare pub fn format_cookie_array(
  name : String,
  values : Array[String],
  explode? : Bool,
) -> String

///|
declare pub fn format_cookie_object(
  name : String,
  entries : Array[(String, String)],
  explode? : Bool,
) -> String

///|
declare pub fn format_bool(value : Bool) -> String

///|
declare pub fn format_int32(value : Int32) -> String

///|
declare pub fn format_int64(value : Int64) -> String

///|
declare pub fn format_uint32(value : UInt32) -> String

///|
declare pub fn format_uint64(value : UInt64) -> String

///|
declare pub fn format_int16(value : Int16) -> String

///|
declare pub fn format_uint16(value : UInt16) -> String

///|
declare pub fn format_byte(value : Byte) -> String

///|
declare pub fn format_double(value : Double) -> String

///|
declare pub fn format_char(value : Char) -> String

///|
declare pub fn format_datetime(value : @time.ZonedDateTime) -> String

///|
declare pub fn form_urlencoded_encode(text : String) -> String

///|
declare pub fn FormUrlEncodedBuilder::new() -> FormUrlEncodedBuilder

///|
declare pub fn FormUrlEncodedBuilder::add(
  self : FormUrlEncodedBuilder,
  name : String,
  value : String,
) -> FormUrlEncodedBuilder

///|
declare pub fn FormUrlEncodedBuilder::add_opt(
  self : FormUrlEncodedBuilder,
  name : String,
  value : String?,
) -> FormUrlEncodedBuilder

///|
declare pub fn FormUrlEncodedBuilder::build(
  self : FormUrlEncodedBuilder,
) -> (String, Bytes)

///|
declare pub fn MultipartBuilder::new(boundary? : String) -> MultipartBuilder

///|
declare pub fn MultipartBuilder::add_part(
  self : MultipartBuilder,
  name~ : String,
  filename? : String,
  content_type? : String,
  headers? : Array[(String, String)],
  data~ : Bytes,
) -> MultipartBuilder

///|
declare pub fn MultipartBuilder::add_text(
  self : MultipartBuilder,
  name~ : String,
  value~ : String,
  headers? : Array[(String, String)],
) -> MultipartBuilder

///|
declare pub fn MultipartBuilder::add_json(
  self : MultipartBuilder,
  name~ : String,
  json~ : @cjson.Json,
  headers? : Array[(String, String)],
) -> MultipartBuilder

///|
declare pub fn MultipartBuilder::add_binary(
  self : MultipartBuilder,
  name~ : String,
  filename? : String,
  content_type? : String,
  headers? : Array[(String, String)],
  data~ : Bytes,
) -> MultipartBuilder

///|
declare pub fn MultipartBuilder::build(
  self : MultipartBuilder,
) -> (String, Bytes)

///|
declare pub fn parse_multipart(
  body : Bytes,
  content_type : String,
  strict? : Bool,
  max_parts? : Int32,
  max_part_size? : Int32,
) -> Array[DecodedPart] raise EncodingError
