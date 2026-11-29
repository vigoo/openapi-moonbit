///|
/// Client error taxonomy.
#derive(Debug)
pub(all) suberror ClientError {
  Http(status~ : Int32, message~ : String)
  Decode(String)
}

///|
/// Type alias and constant.
pub type Headers = Map[String, String]

///|
pub const API_VERSION : String = "v1"

///|
pub async fn[T :  @runtime.Transport] Client::get_account(
  self : Client[T],
  id~ : String,
) -> String raise ClientError {
  id
}
