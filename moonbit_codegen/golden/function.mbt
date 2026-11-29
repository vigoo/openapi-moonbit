///|
/// Builds a URL fragment (params demo).
pub fn build_url(
  base : String,
  path~ : String,
  cursor? : String,
  limit? : Int32 = 10,
) -> String {
  "url=\{base} path=\{path} limit=\{limit}"
}
