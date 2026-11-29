// Black-box tests for the `name` package (against the declared API).

///|
test "@name.split_words handles the shapes in the Golem spec" {
  inspect(
    @name.split_words("AgentMetadataDto").join(","),
    content="Agent,Metadata,Dto",
  )
  inspect(@name.split_words("HttpApi").join(","), content="Http,Api")
  inspect(@name.split_words("McpImport").join(","), content="Mcp,Import")
  inspect(
    @name.split_words("OAuth2Provider").join(","),
    content="O,Auth2,Provider",
  )
  inspect(@name.split_words("HTTPServer").join(","), content="HTTP,Server")
  inspect(@name.split_words("APIKey").join(","), content="API,Key")
  inspect(
    @name.split_words("r#CreateParams").join(","),
    content="Create,Params",
  )
  inspect(
    @name.split_words("PublicOplogEntry_r#ActivatePluginParams").join(","),
    content="Public,Oplog,Entry,Activate,Plugin,Params",
  )
  inspect(@name.split_words("$float").join(","), content="float")
  inspect(@name.split_words("type_").join(","), content="type")
  inspect(
    @name.split_words("AgentFilter_AgentKeyFilter").join(","),
    content="Agent,Filter,Agent,Key,Filter",
  )
  inspect(@name.split_words("v2Api").join(","), content="v2,Api")
  inspect(
    @name.split_words("get_http_endpoints").join(","),
    content="get,http,endpoints",
  )
  inspect(
    @name.split_words("recovery-immediately").join(","),
    content="recovery,immediately",
  )
  inspect(
    @name.split_words("Idempotency-Key").join(","),
    content="Idempotency,Key",
  )
  inspect(@name.split_words("2xx").join(","), content="2,xx")
}

///|
test "case conversions including acronyms and ALL_CAPS" {
  inspect(@name.to_pascal("get_http_endpoints"), content="GetHttpEndpoints")
  inspect(@name.to_pascal("OAuth2Provider"), content="OAuth2Provider")
  inspect(@name.to_pascal("HTTPServer"), content="HttpServer")
  inspect(@name.to_pascal("GOLEM-INVOCATION-ID"), content="GolemInvocationId")
  inspect(@name.to_camel("OAuth2Provider"), content="oAuth2Provider")
  inspect(@name.to_camel("GOLEM-INVOCATION-ID"), content="golemInvocationId")
  inspect(@name.to_camel("HTTPServer"), content="httpServer")
  inspect(@name.to_camel("get_http_endpoints"), content="getHttpEndpoints")
  inspect(@name.to_snake("Idempotency-Key"), content="idempotency_key")
  inspect(@name.to_snake("HTTPServer"), content="http_server")
  inspect(@name.to_snake("APIKey"), content="api_key")
  inspect(@name.to_kebab("HttpApi"), content="http-api")
}

///|
test "keyword escaping and identifiers" {
  inspect(@name.is_keyword("type"), content="true")
  inspect(@name.is_keyword("Self"), content="true")
  inspect(@name.is_keyword("account"), content="false")
  inspect(@name.escape_keyword("type"), content="type_")
  inspect(@name.escape_keyword("name"), content="name")
  inspect(@name.sanitize("r#CreateParams"), content="CreateParams")
  inspect(
    @name.sanitize("PublicOplogEntry_r#ActivatePluginParams"),
    content="PublicOplogEntry_ActivatePluginParams",
  )
  inspect(@name.sanitize("$float"), content="_float")
  inspect(@name.ensure_valid_ident(""), content="__")
  inspect(@name.ensure_valid_ident("_"), content="__")
  inspect(@name.ensure_valid_ident("2xx"), content="_2xx")
  inspect(@name.ident_pascal("r#CreateParams"), content="CreateParams")
  inspect(
    @name.ident_pascal("PublicOplogEntry_r#ActivatePluginParams"),
    content="PublicOplogEntryActivatePluginParams",
  )
  inspect(@name.ident_pascal("$float"), content="Float")
  inspect(@name.ident_pascal("2xx"), content="V2Xx")
  inspect(@name.ident_pascal(""), content="Unnamed")
  inspect(@name.ident_pascal("$$$"), content="Unnamed")
  inspect(@name.ident_snake("type"), content="type_")
  inspect(@name.ident_snake("r#CreateParams"), content="create_params")
  inspect(@name.ident_snake("displayName"), content="display_name")
  inspect(@name.ident_snake("$float"), content="float")
  inspect(@name.ident_snake(""), content="__")
  inspect(
    @name.ident_snake("recovery-immediately"),
    content="recovery_immediately",
  )
}

///|
test "full keyword and reserved-keyword escaping table" {
  let all_keywords : Array[String] = [
    "_", "and", "as", "async", "break", "catch", "const", "continue", "declare",
    "defer", "derive", "else", "enum", "enumview", "errdefer", "extenum", "extend",
    "extern", "false", "fn", "for", "guard", "if", "impl", "import", "in", "is",
    "let", "letrec", "lexmatch", "lexscan", "loop", "match", "mut", "nobreak", "nocancel",
    "noraise", "package", "priv", "proof_assert", "proof_let", "pub", "raise", "readonly",
    "return", "struct", "suberror", "test", "throw", "trait", "true", "try", "type",
    "using", "var", "where", "while", "with", "abstract", "alias", "assert", "await",
    "constructor", "do", "dyn", "final", "include", "local", "macro", "member", "method",
    "module", "move", "override", "protected", "ref", "static", "super", "typeof",
    "unsafe", "use", "virtual", "yield", "self", "Self",
  ]
  for kw in all_keywords {
    inspect(@name.is_keyword(kw), content="true")
    inspect(@name.escape_keyword(kw), content=kw + "_")
  }
}

///|
test "namer allocates unique value and type names" {
  let namer = @name.Namer::new()
  inspect(namer.unique("field"), content="field")
  inspect(namer.unique("field"), content="field2")
  inspect(namer.unique("field"), content="field3")
  inspect(namer.unique("field"), content="field4")
  namer.reserve("other")
  inspect(namer.unique("other"), content="other2")
  inspect(namer.is_taken("other"), content="true")
  inspect(namer.is_taken("free"), content="false")
  // type-position allocator guarantees [A-Z] start
  let types = @name.Namer::new()
  inspect(types.unique_type("2xx"), content="V2xx")
  inspect(types.unique_type("2xx"), content="V2xx2")
  inspect(types.unique_type(""), content="Unnamed")
  inspect(types.unique_type("Self"), content="Self_")
  // scopes are independent
  let other_scope = @name.Namer::new()
  inspect(other_scope.unique("field"), content="field")
}
