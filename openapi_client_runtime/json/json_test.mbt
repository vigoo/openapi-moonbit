// Blackbox tests for `openapi_client_runtime/json`.

///|
test "exact int64 (incl. MIN/MAX) and uint64 (incl. MAX) number round-trips" {
  let obj = @json.ObjectBuilder::new()
    .field("u64_max", @json.write_uint64(18446744073709551615UL))
    .field("i64_min", @json.write_int64(-9223372036854775808L))
    .field("i64_max", @json.write_int64(9223372036854775807L))
    .field("u32", @json.write_uint32(4294967295U))
    .field("u16", @json.write_uint16((65535).to_uint16()))
    .field("i16", @json.write_int16(Int16::from_int(-32768)))
    .field("byte", @json.write_byte(b'\xFF'))
    .field("ch", @json.write_char('λ'))
    .build()
  let wire = obj.stringify()
  inspect(wire.contains("18446744073709551615"), content="true")
  inspect(wire.contains("-9223372036854775808"), content="true")
  let parsed = @json.parse_json(wire)
  let r = @json.JsonReader::root(parsed)
  inspect(r.field("u64_max").read_uint64(), content="18446744073709551615")
  inspect(r.field("i64_min").read_int64(), content="-9223372036854775808")
  inspect(r.field("i64_max").read_int64(), content="9223372036854775807")
  inspect(r.field("u32").read_uint32(), content="4294967295")
  inspect(r.field("u16").read_uint16().to_int(), content="65535")
  inspect(r.field("i16").read_int16().to_int(), content="-32768")
  inspect(r.field("byte").read_byte().to_int(), content="255")
  inspect(r.field("ch").read_char(), content="λ")
}

///|
test "range errors and structured RFC 6901 DecodeContext paths" {
  let parsed = @json.parse_json(
    "{\"items\": [{\"count\": 300}, {\"badChar\": \"ab\"}]}",
  )
  let r = @json.JsonReader::root(parsed)
  let items = r.field("items").read_array()
  let err1 = Ok(items[0].field("count").read_byte()) catch {
    @cjson.JsonDecodeError((ctx, msg)) => Err("\{ctx}: \{msg}")
  }
  debug_inspect(
    err1,
    content="Err(\"/items/0/count: byte (uint8) out of range: 300\")",
  )
  let err2 = Ok(items[1].field("badChar").read_char()) catch {
    @cjson.JsonDecodeError((ctx, msg)) => Err("\{ctx}: \{msg}")
  }
  debug_inspect(
    err2,
    content="Err(\"/items/1/badChar: expected single-character string\")",
  )
  let err3 = Ok(items[0].field("missing").path()) catch {
    @cjson.JsonDecodeError((ctx, msg)) => Err("\{ctx}: \{msg}")
  }
  debug_inspect(
    err3,
    content="Err(\"/items/0/missing: missing required field\")",
  )
}

///|
test "field presence helpers: required, required-nullable, optional" {
  let parsed = @json.parse_json(
    "{\"req\": \"ok\", \"reqNull\": null, \"optNull\": null}",
  )
  let r = @json.JsonReader::root(parsed)
  inspect(r.req_field("req", x => x.read_string()), content="ok")
  debug_inspect(
    r.req_nullable_field("reqNull", x => x.read_string()),
    content="None",
  )
  debug_inspect(r.opt_field_as("optNull", x => x.read_string()), content="None")
  debug_inspect(r.opt_field_as("absent", x => x.read_string()), content="None")
  // Missing required-nullable raises
  let missing_rn = Ok(r.req_nullable_field("absent", x => x.read_string())) catch {
    @cjson.JsonDecodeError((ctx, _)) => Err(ctx.to_string())
  }
  debug_inspect(missing_rn, content="Err(\"/absent\")")
}

///|
test "base64 encode/decode round-trip and invalid rejection" {
  let raw = Bytes::from_array([b'\x00', b'\x01', b'\xFE', b'\xFF', b'A'])
  let encoded = @json.base64_encode(raw)
  inspect(encoded, content="AAH+/0E=")
  inspect(@json.base64_decode(encoded) == raw, content="true")
  let bad = Ok(@json.base64_decode("!!!not-base64!!!")) catch {
    @cjson.JsonDecodeError((_, msg)) => Err(msg)
  }
  debug_inspect(bad, content="Err(\"invalid base64 data\")")
}

///|
test "RFC 3339 date-time parsing, leap years, timezone offsets, and UTC formatting" {
  // Unix epoch
  let epoch = @json.rfc3339_parse("1970-01-01T00:00:00Z")
  inspect(epoch.to_unix_second(), content="0")
  inspect(@json.rfc3339_format_utc(epoch), content="1970-01-01T00:00:00Z")
  // Century non-leap / leap-year boundary check (Howard Hinnant -doe/100 term!)
  let y2000 = @json.rfc3339_parse("2000-02-29T12:34:56.789Z")
  inspect(@json.rfc3339_format_utc(y2000), content="2000-02-29T12:34:56.789Z")
  let y2024 = @json.rfc3339_parse("2024-02-29T23:59:59.123456789Z")
  inspect(
    @json.rfc3339_format_utc(y2024),
    content="2024-02-29T23:59:59.123456789Z",
  )
  // Non-UTC offset normalized to UTC
  let shifted = @json.rfc3339_parse("2026-11-28T18:30:00+02:00")
  inspect(@json.rfc3339_format_utc(shifted), content="2026-11-28T16:30:00Z")
  // Non-UTC ZonedDateTime formatted as UTC
  let plus2 = @time.fixed_zone("UTC+2", 7200)
  let non_utc_dt = @time.unix(shifted.to_unix_second(), zone=plus2)
  inspect(@json.rfc3339_format_utc(non_utc_dt), content="2026-11-28T16:30:00Z")
  // Reject invalid calendar dates (1900 & 2025 are NOT leap years; April has 30 days)
  for
    bad_ts in [
      "1900-02-29T00:00:00Z", "2025-02-29T00:00:00Z", "2025-04-31T00:00:00Z", "2025-13-01T00:00:00Z",
      "2025-01-01T24:00:00Z", "2025-01-01T00:00:00+25:00", "2025-01-01T00:00:00.",
      "not-a-date",
    ] {
    let res = Ok(@json.rfc3339_parse(bad_ts)) catch {
      @cjson.JsonDecodeError(_) => Err("bad")
    }
    inspect(res is Err(_), content="true")
  }
}

///|
test "ObjectBuilder opt_field omits None, nullable_field emits null, merge_object preserves tag" {
  let payload = @json.ObjectBuilder::new()
    .field("type", @json.write_string("Inner"))
    .field("key", @json.write_string("k1"))
    .build()
  let merged = @json.ObjectBuilder::new()
    .field("type", @json.write_string("Outer"))
    .opt_field("absent", None)
    .nullable_field("explicitNull", None)
    .merge_object(payload)
    .build()
  let r = @json.JsonReader::root(merged)
  inspect(r.field("type").read_string(), content="Outer")
  inspect(r.field("key").read_string(), content="k1")
  inspect(r.opt_field("absent") is None, content="true")
  inspect(r.field("explicitNull").is_null(), content="true")
  // Mutating builder after build() does not mutate already-built Json.
  let b = @json.ObjectBuilder::new().field("a", @json.write_int32(1))
  let snap = b.build()
  let _ = b.field("b", @json.write_int32(2))
  assert_eq(@json.JsonReader::root(snap).opt_field("b") is None, true)
  // Non-finite doubles encode as null for valid RFC 8259 JSON.
  assert_eq(@json.write_double(0.0 / 0.0) is @cjson.Null, true)
  assert_eq(@json.write_double(1.0 / 0.0) is @cjson.Null, true)
}

///|
test "integer readers reject strings, accept exact scientific/decimal ints, and report target type" {
  let obj = @json.parse_json(
    "{\"str\":\"42\",\"dec\":1.0,\"sci\":1.5e2,\"negZero\":-0,\"frac\":1.5,\"huge\":1e1000000,\"neg\":-1}",
  )
  let r = @json.JsonReader::root(obj)
  assert_eq(r.field("dec").read_int32(), 1)
  assert_eq(r.field("sci").read_uint64(), 150UL)
  assert_eq(r.field("negZero").read_uint64(), 0UL)
  assert_eq(r.field("negZero").read_int64(), 0L)
  let str_err = Ok(r.field("str").read_byte()) catch {
    @cjson.JsonDecodeError((_, msg)) => Err(msg)
  }
  assert_eq(str_err, Err("expected byte (uint8)"))
  let neg_byte_err = Ok(r.field("neg").read_byte()) catch {
    @cjson.JsonDecodeError((_, msg)) => Err(msg)
  }
  assert_eq(neg_byte_err, Err("byte (uint8) out of range: -1"))
  let frac_err = Ok(r.field("frac").read_int64()) catch {
    @cjson.JsonDecodeError(_) => Err("bad")
  }
  assert_eq(frac_err is Err(_), true)
  let huge_err = Ok(r.field("huge").read_uint64()) catch {
    @cjson.JsonDecodeError(_) => Err("bad")
  }
  assert_eq(huge_err is Err(_), true)
}

///|
test "RFC 3339 negative UTC years and leap-second UTC 23:59 validation" {
  // Negative UTC year formats with leading '-' before 4 padded digits
  let pre_zero = @json.rfc3339_parse("0000-01-01T00:00:00+01:00")
  inspect(@json.rfc3339_format_utc(pre_zero), content="-0001-12-31T23:00:00Z")
  // Valid leap seconds at UTC 23:59:60 (both Z and shifted offset)
  let leap_utc = @json.rfc3339_parse("2016-12-31T23:59:60Z")
  inspect(
    @json.rfc3339_format_utc(leap_utc),
    content="2016-12-31T23:59:59.999999999Z",
  )
  let leap_shifted = @json.rfc3339_parse("2017-01-01T01:59:60+02:00")
  inspect(
    @json.rfc3339_format_utc(leap_shifted),
    content="2016-12-31T23:59:59.999999999Z",
  )
  // Invalid leap second not at UTC 23:59
  let bad_leap = Ok(@json.rfc3339_parse("2025-05-15T12:34:60Z")) catch {
    @cjson.JsonDecodeError(_) => Err("bad")
  }
  assert_eq(bad_leap is Err(_), true)
}
