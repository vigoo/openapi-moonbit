// Table-driven blackbox tests for `openapi_client_runtime/encoding`.

///|
test "RFC 3986 percent_encode handles unreserved, reserved, and multi-byte UTF-8" {
  inspect(@encoding.percent_encode("abc-123._~"), content="abc-123._~")
  inspect(
    @encoding.percent_encode("hello world/a?b=c&d#e"),
    content="hello%20world%2Fa%3Fb%3Dc%26d%23e",
  )
  inspect(@encoding.percent_encode("é"), content="%C3%A9")
}

///|
test "expand_path encodes segments, supports styles, and rejects missing params" {
  let expanded = @encoding.expand_path("/v1/envs/{env_id}/agents/{agent_id}", [
    ("env_id", "a/b"),
    ("agent_id", "agent 1"),
  ])
  inspect(expanded, content="/v1/envs/a%2Fb/agents/agent%201")
  let styled = @encoding.expand_path("/items/{ids}", [], pre_encoded=[
    (
      "ids",
      @encoding.format_path_array(
        "ids",
        ["a", "b c"],
        style=@encoding.Matrix,
        explode=true,
      ),
    ),
  ])
  inspect(styled, content="/items/;ids=a;ids=b%20c")
  let missing = Ok(@encoding.expand_path("/v1/{missing}", [])) catch {
    @encoding.MissingPathParam(name) => Err(name)
    _ => Err("other")
  }
  debug_inspect(missing, content="Err(\"missing\")")
}

///|
test "query styles (form, spaceDelimited, pipeDelimited, deepObject) with explode" {
  let q_form_exp = @encoding.QueryBuilder::new()
    .add_array(
      "color",
      ["blue", "light green"],
      style=@encoding.Form,
      explode=true,
    )
    .add_opt_scalar("cursor", None)
    .add_opt_scalar("limit", Some("20"))
    .build()
  inspect(q_form_exp, content="color=blue&color=light%20green&limit=20")
  let q_form_noexp = @encoding.QueryBuilder::new()
    .add_array("color", ["blue", "black"], style=@encoding.Form, explode=false)
    .build()
  inspect(q_form_noexp, content="color=blue,black")
  let q_space = @encoding.QueryBuilder::new()
    .add_array(
      "color",
      ["blue", "black"],
      style=@encoding.SpaceDelimited,
      explode=false,
    )
    .build()
  inspect(q_space, content="color=blue%20black")
  let q_pipe = @encoding.QueryBuilder::new()
    .add_array(
      "color",
      ["blue", "black"],
      style=@encoding.PipeDelimited,
      explode=false,
    )
    .build()
  inspect(q_pipe, content="color=blue%7Cblack")
  let q_deep = @encoding.QueryBuilder::new()
    .add_object(
      "filter",
      [("role", "admin"), ("env", "prod 1")],
      style=@encoding.DeepObject,
      explode=true,
    )
    .build()
  inspect(q_deep, content="filter[role]=admin&filter[env]=prod%201")
}

///|
test "header, cookie, and URL joining" {
  inspect(@encoding.format_header_array(["a", "b"]), content="a,b")
  inspect(
    @encoding.format_header_object([("k1", "v1"), ("k2", "v2")], explode=true),
    content="k1=v1,k2=v2",
  )
  inspect(
    @encoding.format_cookie_scalar("session", "abc"),
    content="session=abc",
  )
  inspect(
    @encoding.format_cookie_array("ids", ["1", "2"], explode=true),
    content="ids=1; ids=2",
  )
  inspect(
    @encoding.join_url(
      "https://api.golem.cloud/v1/",
      "/agents",
      query="limit=10",
    ),
    content="https://api.golem.cloud/v1/agents?limit=10",
  )
  inspect(
    @encoding.join_url("https://api.golem.cloud", "/agents?a=1", query="b=2"),
    content="https://api.golem.cloud/agents?a=1&b=2",
  )
}

///|
test "multipart writer encodes JSON + binary parts and avoids boundary collisions" {
  let wasm = Bytes::from_array([b'\x00', b'a', b's', b'm', b'\x01', b'\x00'])
  let (ct, body) = @encoding.MultipartBuilder::new(boundary="B123")
    .add_json(
      name="metadata",
      json=@cjson.Json::object(Map([("name", @cjson.Json::string("demo"))])),
    )
    .add_binary(name="componentWasm", filename="mod\"1.wasm", data=wasm)
    .build()
  inspect(ct, content="multipart/form-data; boundary=B123")
  let text = @runtime.utf8_decode(body)
  inspect(
    text.contains(
      "Content-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json\r\n\r\n{\"name\":\"demo\"}\r\n",
    ),
    content="true",
  )
  inspect(
    text.contains(
      "filename=\"mod%221.wasm\"\r\nContent-Type: application/octet-stream\r\n\r\n",
    ),
    content="true",
  )
  inspect(text.has_suffix("--B123--\r\n"), content="true")
  // Boundary collision avoidance: payload literally contains `--B123`
  let (safe_ct, _) = @encoding.MultipartBuilder::new(boundary="B123")
    .add_text(name="evil", value="contains --B123 inside")
    .build()
  inspect(safe_ct, content="multipart/form-data; boundary=B123_1")
  // Boundary injection & RFC 2046 70-char cap
  let (inj_ct, _) = @encoding.MultipartBuilder::new(
      boundary="abc; charset=utf-8 ",
    )
    .add_text(name="a\\b", value="v")
    .build()
  assert_eq(inj_ct.contains("; charset="), false)
  let long_boundary = "A".repeat(80)
  let (long_ct, _) = @encoding.MultipartBuilder::new(boundary=long_boundary)
    .add_text(name="f", value="--" + "A".repeat(55))
    .build()
  let emitted_boundary = long_ct["multipart/form-data; boundary=".length():].to_owned()
  assert_eq(emitted_boundary.length() <= 70, true)
  // Backslash and CTL/NUL sanitization in disposition & content-type (M1: no CTLs re-injected in filename*)
  let (esc_ct, esc_body) = @encoding.MultipartBuilder::new(boundary="B1")
    .add_binary(
      name="a\\",
      filename="b\"\r\n.bin",
      content_type="text/plain\u{0}\r\nX-Injected: 1",
      data=b"x",
    )
    .build()
  let esc_text = @runtime.utf8_decode(esc_body)
  assert_eq(esc_text.contains("name=\"a%5C\"; filename=\"b%22.bin\""), true)
  assert_eq(esc_text.contains("filename*="), false)
  assert_eq(
    esc_text.contains("Content-Type: text/plainX-Injected: 1\r\n"),
    true,
  )
  let esc_parts = @encoding.parse_multipart(esc_body, esc_ct)
  assert_eq(esc_parts.length(), 1)
  assert_eq(esc_parts[0].filename, Some("b%22.bin"))
}

///|
test "join_url, expand_path, matrix empty object, and cookie injection edge cases" {
  // Base query, query-only path, fragment, bare scheme, root slash
  assert_eq(
    @encoding.join_url("https://api.example.com/v1?key=1", "/items"),
    "https://api.example.com/v1/items?key=1",
  )
  assert_eq(
    @encoding.join_url("https://api.example.com/v1", "?a=1"),
    "https://api.example.com/v1?a=1",
  )
  assert_eq(
    @encoding.join_url("https://api.example.com", "/items#sec", query="a=1"),
    "https://api.example.com/items?a=1#sec",
  )
  assert_eq(@encoding.join_url("https://", "/items"), "https://items")
  assert_eq(@encoding.join_url("/", ""), "/")
  // Malformed templates rejected
  for bad_tpl in ["/items/{}", "/items/{a{b}", "/items/foo}"] {
    let res = Ok(@encoding.expand_path(bad_tpl, [("a{b", "1")])) catch {
      @encoding.InvalidValue(_) => Err("invalid")
      _ => Err("other")
    }
    assert_eq(res, Err("invalid"))
  }
  // Matrix empty object matches Matrix empty array
  assert_eq(
    @encoding.format_path_object(
      "ids",
      [],
      style=@encoding.Matrix,
      explode=false,
    ),
    ";ids",
  )
  assert_eq(
    @encoding.format_path_object(
      "ids",
      [],
      style=@encoding.Matrix,
      explode=true,
    ),
    ";ids",
  )
  // Cookie defaults to explode=true and enforces RFC 6265 §4.1.1 cookie-octet
  assert_eq(@encoding.format_cookie_array("ids", ["1", "2"]), "ids=1; ids=2")
  assert_eq(
    @encoding.format_cookie_scalar("session", "abc; admin=true\r\nX: 1"),
    "session=abc%3B%20admin=trueX:%201",
  )
}

///|
test "moonmime RFC 7578/2046 multipart round-trip, RFC 5987 filename*, custom headers, form-urlencoded, and RFC 3986 dot segments" {
  let mb = @encoding.MultipartBuilder::new()
  let _ = mb
    .add_text(name="note", value="hello world")
    .add_json(
      name="meta",
      json=@cjson.Json::object(Map([("rev", @cjson.Json::number(2.0))])),
      headers=[("X-Part-Id", "p1")],
    )
    .add_binary(
      name="file",
      filename="résumé.wasm",
      content_type="application/wasm",
      data=b"\x00asm\x01\x00\x00\x00",
    )
  let (ct, body) = mb.build()
  assert_true(ct.has_prefix("multipart/form-data; boundary="))
  let raw_str = @runtime.utf8_decode(body)
  assert_true(raw_str.contains("filename*=UTF-8''"))
  assert_true(raw_str.contains("X-Part-Id: p1\r\n"))

  // Round-trip via moonmime parser
  let parts = @encoding.parse_multipart(body, ct)
  assert_eq(parts.length(), 3)
  assert_eq(parts[0].name, "note")
  assert_eq(@runtime.utf8_decode(parts[0].data), "hello world")
  assert_eq(parts[1].name, "meta")
  assert_eq(parts[1].content_type, Some("application/json"))
  assert_eq(parts[2].name, "file")
  assert_eq(parts[2].filename, Some("résumé.wasm"))
  assert_eq(parts[2].data, b"\x00asm\x01\x00\x00\x00")

  // WHATWG application/x-www-form-urlencoded (H5: `~` must be `%7E`)
  let (fct, fbody) = @encoding.FormUrlEncodedBuilder::new()
    .add("q", "hello world & ~more")
    .add_opt("empty", None)
    .add_opt("lang", Some("moon*bit"))
    .build()
  assert_eq(fct, "application/x-www-form-urlencoded")
  assert_eq(
    @runtime.utf8_decode(fbody),
    "q=hello+world+%26+%7Emore&lang=moon*bit",
  )

  // RFC 6265 §4.1.1 cookie names forbid `=` and HTTP separators (H4)
  assert_eq(@encoding.format_cookie_scalar("a=b", "c=d"), "a%3Db=c=d")
  assert_eq(
    @encoding.format_cookie_array("k;x", ["1", "2"]),
    "k%3Bx=1; k%3Bx=2",
  )

  // Strict multipart parsing rejects truncated/garbage bodies (H3)
  let bad_mp = Ok(
    @encoding.parse_multipart(
      b"--B1\r\nContent-Disposition: form-data; name=\"x\"\r\n\r\nhi", "multipart/form-data; boundary=B1",
    ),
  ) catch {
    @encoding.InvalidValue(_) => Err("malformed")
    _ => Err("other")
  }
  assert_eq(bad_mp, Err("malformed"))

  // Multipart >1 MiB payload round-trips cleanly with default 64 MiB limit (H3)
  let big_bytes = Bytes::make(1_100_000, b'z')
  let (big_ct, big_body) = @encoding.MultipartBuilder::new()
    .add_binary(name="wasm", data=big_bytes)
    .build()
  let big_parts = @encoding.parse_multipart(big_body, big_ct)
  assert_eq(big_parts.length(), 1)
  assert_eq(big_parts[0].data.length(), 1_100_000)

  // RFC 3986 §5.2.4 dot-segment normalization (H6)
  assert_eq(
    @encoding.join_url("https://api.example.com/v1/a/b", "../c/./d"),
    "https://api.example.com/v1/a/c/d",
  )
  assert_eq(
    @encoding.join_url("https://api.example.com", "/a//b.json"),
    "https://api.example.com/a//b.json",
  )
  assert_eq(
    @encoding.join_url("https://api.example.com", "/a//../b"),
    "https://api.example.com/a/b",
  )
  assert_eq(@encoding.join_url(".", ""), "")
  assert_eq(@encoding.join_url("..", ""), "")
  assert_eq(@encoding.join_url("", "."), "/")
  assert_eq(@encoding.join_url("", ".."), "/")
  assert_eq(
    @encoding.join_url("//cdn.example.com/a", "../b"),
    "//cdn.example.com/b",
  )
}
