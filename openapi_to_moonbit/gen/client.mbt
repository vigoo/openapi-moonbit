// Generated client core files: `error.mbt`, `config.mbt`, `client.mbt` (plan 5.5).

///|
fn GenContext::emit_error_file(
  self : GenContext,
) -> GeneratedFile raise @doc.CodegenError {
  let file = @doc.SourceFile::with_header(self.header_lines())
  let variants : Array[@doc.EnumVariant] = [
    {
      name: "Transport",
      payload: [(None, @doc.TypeExpr::qualified("runtime", "TransportError"))],
      doc: @doc.DocComment::new(["Underlying HTTP transport failure."]),
    },
    {
      name: "Decode",
      payload: [
        (Some("status"), @doc.Name("Int32")),
        (Some("message"), @doc.Name("String")),
        (Some("body"), @doc.Name("String")),
      ],
      doc: @doc.DocComment::new(["Response body or header failed to decode."]),
    },
    {
      name: "InvalidParam",
      payload: [
        (Some("name"), @doc.Name("String")),
        (Some("message"), @doc.Name("String")),
      ],
      doc: @doc.DocComment::new(["Operation parameter could not be serialized."]),
    },
    {
      name: "Api",
      payload: [
        (Some("status"), @doc.Name("Int32")),
        (Some("body"), @doc.Name("String")),
        (Some("parsed"), @doc.TypeExpr::qualified("cjson", "Json").optional()),
      ],
      doc: @doc.DocComment::new([
        "Non-success HTTP status returned by the server.",
      ]),
    },
  ]
  if self.client_uses_ws {
    variants.push({
      name: "WebSocket",
      payload: [(None, @doc.TypeExpr::qualified("ws", "WsError"))],
      doc: @doc.DocComment::new(["WebSocket upgrade or session error."]),
    })
  }
  file.push(
    @doc.suberror_item(
      @doc.DocComment::new([
        "Error taxonomy returned by all generated client operations.",
      ]),
      {
        name: self.cfg.error_name,
        vis: @doc.PubAll,
        variants,
        derives: ["Debug", "Eq"],
      },
    ),
  )
  let err_name = self.cfg.error_name
  let show_arms : Array[String] = [
    "  \{err_name}::Transport(err) => logger.write_object(err)",
    "  \{err_name}::Decode(status~, message~, body=_) => {\n    logger.write_string(\"Failed to decode response (HTTP \")\n    logger.write_object(status)\n    logger.write_string(\")\")\n    if !message.is_empty() {\n      logger.write_string(\": \")\n      logger.write_string(message)\n    }\n  }",
    "  \{err_name}::InvalidParam(name~, message~) => {\n    logger.write_string(\"Invalid parameter '\")\n    logger.write_string(name)\n    logger.write_string(\"'\")\n    if !message.is_empty() {\n      logger.write_string(\": \")\n      logger.write_string(message)\n    }\n  }",
    "  \{err_name}::Api(status~, body~, parsed=_) => {\n    logger.write_string(\"API error (HTTP \")\n    logger.write_object(status)\n    logger.write_string(\")\")\n    let trimmed = body.trim()\n    if !trimmed.is_empty() {\n      logger.write_string(\": \")\n      logger.write_view(trimmed)\n    }\n  }",
  ]
  if self.client_uses_ws {
    show_arms.push("  \{err_name}::WebSocket(err) => logger.write_object(err)")
  }
  let show_arms_str = show_arms.join("\n")
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Impl({
        vis: @doc.Pub,
        type_params: [],
        method_type_params: [],
        self_type: @doc.Name(self.cfg.error_name),
        trait_: @doc.Name("Show"),
        method_name: "output",
        params: [
          @doc.FnParam::positional("self", @doc.Name(self.cfg.error_name)),
          @doc.FnParam::positional("logger", @doc.Name("Logger").object()),
        ],
        return_type: Some(@doc.Name("Unit")),
        error: @doc.NoRaise,
        body: "match self {\n\{show_arms_str}\n}",
      }),
    ),
  )
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Extend({
        vis: @doc.Pub,
        type_name: @doc.Name(self.cfg.error_name),
        trait_: @doc.Name("Show"),
        methods: ["to_string"],
      }),
    ),
  )
  { path: "error.mbt", content: @fmt.render_file(file), }
}

///|
fn GenContext::default_base_url(self : GenContext) -> String {
  match self.cfg.default_base_url {
    Some(u) => u
    None =>
      match self.ir.servers() {
        [first, ..] => first.default_url()
        [] => ""
      }
  }
}

///|
fn GenContext::emit_config_file(
  self : GenContext,
  root_type_namer : @name.Namer,
) -> GeneratedFile raise @doc.CodegenError {
  let file = @doc.SourceFile::with_header(self.header_lines())
  let auth_variants : Array[@doc.EnumVariant] = [
    {
      name: "None",
      payload: [],
      doc: @doc.DocComment::new(["No authentication credentials."]),
    },
    {
      name: "Bearer",
      payload: [(None, @doc.Name("String"))],
      doc: @doc.DocComment::new(["HTTP `Authorization: Bearer <token>`."]),
    },
    {
      name: "Basic",
      payload: [
        (Some("username"), @doc.Name("String")),
        (Some("password"), @doc.Name("String")),
      ],
      doc: @doc.DocComment::new(["HTTP `Authorization: Basic <base64>`."]),
    },
    {
      name: "ApiKeyHeader",
      payload: [
        (Some("name"), @doc.Name("String")),
        (Some("value"), @doc.Name("String")),
      ],
      doc: @doc.DocComment::new(["API key sent in a request header."]),
    },
    {
      name: "ApiKeyQuery",
      payload: [
        (Some("name"), @doc.Name("String")),
        (Some("value"), @doc.Name("String")),
      ],
      doc: @doc.DocComment::new(["API key appended as a query parameter."]),
    },
    {
      name: "ApiKeyCookie",
      payload: [
        (Some("name"), @doc.Name("String")),
        (Some("value"), @doc.Name("String")),
      ],
      doc: @doc.DocComment::new(["API key sent in the `Cookie` header."]),
    },
    {
      name: "Combined",
      payload: [(None, @doc.Name("Auth").array())],
      doc: @doc.DocComment::new([
        "Apply multiple authentication schemes together (AND security requirements).",
      ]),
    },
  ]
  file.push(
    @doc.enum_item(
      @doc.DocComment::new([
        "Authentication strategy applied to client requests.",
      ]),
      {
        name: "Auth",
        type_params: [],
        vis: @doc.PubAll,
        variants: auth_variants,
        derives: ["Debug", "Eq"],
        non_exhaustive: false,
      },
    ),
  )
  // Spec-driven Auth convenience constructors per declared security scheme (plan 7.3)
  let scheme_namer = @name.Namer::new()
  scheme_namer.reserve("equal")
  scheme_namer.reserve("debug_write")
  scheme_namer.reserve("output")
  scheme_namer.reserve("to_string")
  for scheme in self.ir.security_schemes() {
    let fn_name = scheme_namer.unique(@name.ident_snake(scheme.name))
    let doc_lines = match scheme.description {
      Some(d) => [d]
      None => ["Credentials for OpenAPI security scheme `\{scheme.name}`."]
    }
    match scheme.type_ {
      @spec.Http(scheme=http_scheme, ..) => {
        let lower_scheme = http_scheme.to_lower()
        if lower_scheme == "basic" {
          file.push(
            @doc.item(
              @doc.DocComment::new(doc_lines),
              @doc.Decl::Fn({
                self_type: Some("Auth"),
                name: fn_name,
                type_params: [],
                params: [
                  @doc.FnParam::labelled("username", @doc.Name("String")),
                  @doc.FnParam::labelled("password", @doc.Name("String")),
                ],
                return_type: Some(@doc.Name("Auth")),
                is_async: false,
                error: @doc.NoRaise,
                vis: @doc.Pub,
                body: "Auth::Basic(username~, password~)",
              }),
            ),
          )
        } else if lower_scheme == "bearer" {
          file.push(
            @doc.item(
              @doc.DocComment::new(doc_lines),
              @doc.Decl::Fn({
                self_type: Some("Auth"),
                name: fn_name,
                type_params: [],
                params: [@doc.FnParam::positional("token", @doc.Name("String"))],
                return_type: Some(@doc.Name("Auth")),
                is_async: false,
                error: @doc.NoRaise,
                vis: @doc.Pub,
                body: "Auth::Bearer(token)",
              }),
            ),
          )
        }
      }
      @spec.ApiKey(location~, name=wire_name) => {
        let ctor = match location {
          @spec.Header => "Auth::ApiKeyHeader"
          @spec.Query => "Auth::ApiKeyQuery"
          @spec.Cookie => "Auth::ApiKeyCookie"
          @spec.Path => "Auth::ApiKeyHeader"
        }
        file.push(
          @doc.item(
            @doc.DocComment::new(doc_lines),
            @doc.Decl::Fn({
              self_type: Some("Auth"),
              name: fn_name,
              type_params: [],
              params: [@doc.FnParam::positional("value", @doc.Name("String"))],
              return_type: Some(@doc.Name("Auth")),
              is_async: false,
              error: @doc.NoRaise,
              vis: @doc.Pub,
              body: "\{ctor}(name=\{mbt_string_lit(wire_name)}, value~)",
            }),
          ),
        )
      }
      @spec.Oauth2(flows~) => {
        match flows.authorization_code {
          Some(f) => {
            match f.authorization_url {
              Some(u) => doc_lines.push("Authorization URL: `\{u}`.")
              None => ()
            }
            match f.token_url {
              Some(u) => doc_lines.push("Token URL: `\{u}`.")
              None => ()
            }
          }
          None =>
            match flows.client_credentials {
              Some(f) =>
                match f.token_url {
                  Some(u) => doc_lines.push("Token URL: `\{u}`.")
                  None => ()
                }
              None => ()
            }
        }
        file.push(
          @doc.item(
            @doc.DocComment::new(doc_lines),
            @doc.Decl::Fn({
              self_type: Some("Auth"),
              name: fn_name,
              type_params: [],
              params: [
                @doc.FnParam::positional("access_token", @doc.Name("String")),
              ],
              return_type: Some(@doc.Name("Auth")),
              is_async: false,
              error: @doc.NoRaise,
              vis: @doc.Pub,
              body: "Auth::Bearer(access_token)",
            }),
          ),
        )
      }
      @spec.OpenIdConnect(url~) => {
        if url != "" {
          doc_lines.push("OpenID Connect discovery URL: `\{url}`.")
        }
        file.push(
          @doc.item(
            @doc.DocComment::new(doc_lines),
            @doc.Decl::Fn({
              self_type: Some("Auth"),
              name: fn_name,
              type_params: [],
              params: [
                @doc.FnParam::positional("access_token", @doc.Name("String")),
              ],
              return_type: Some(@doc.Name("Auth")),
              is_async: false,
              error: @doc.NoRaise,
              vis: @doc.Pub,
              body: "Auth::Bearer(access_token)",
            }),
          ),
        )
      }
      @spec.Other(_) => ()
    }
  }
  let servers = self.ir.servers()
  let default_base = self.default_base_url()
  let has_server_vars = servers.iter().any(s => !s.variables.is_empty())
  let emits_server_enum = has_server_vars || servers.length() > 1
  if emits_server_enum {
    root_type_namer.reserve("Server")
    emit_servers_block(servers, root_type_namer, file)
  }
  file.push(
    @doc.struct_item(
      @doc.DocComment::new([
        "Configuration shared by all operations on a client instance.",
      ]),
      {
        name: "ClientConfig",
        type_params: [],
        vis: @doc.PubAll,
        fields: [
          {
            name: "base_url",
            ty: @doc.Name("String"),
            mut_: false,
            vis: @doc.Private,
            doc: @doc.DocComment::new([
              "Base service URL (e.g. `https://api.example.com`).",
            ]),
            attrs: [],
          },
          {
            name: "auth",
            ty: @doc.Name("Auth"),
            mut_: false,
            vis: @doc.Private,
            doc: @doc.DocComment::new(["Authentication credentials."]),
            attrs: [],
          },
          {
            name: "default_headers",
            ty: @doc.TypeExpr::qualified("runtime", "Headers"),
            mut_: false,
            vis: @doc.Private,
            doc: @doc.DocComment::new([
              "Default headers sent on every request unless overridden.",
            ]),
            attrs: [],
          },
        ],
        derives: ["Debug", "Eq"],
      },
    ),
  )
  file.push(
    @doc.item(
      @doc.DocComment::new([
        "Construct a `ClientConfig` with defaults from the OpenAPI spec.",
      ]),
      @doc.Decl::Fn({
        self_type: Some("ClientConfig"),
        name: "new",
        type_params: [],
        params: [
          @doc.FnParam::defaulted(
            "base_url",
            @doc.Name("String"),
            mbt_string_lit(default_base),
          ),
          @doc.FnParam::defaulted("auth", @doc.Name("Auth"), "Auth::None"),
          @doc.FnParam::optional(
            "default_headers",
            @doc.TypeExpr::qualified("runtime", "Headers"),
          ),
        ],
        return_type: Some(@doc.Name("ClientConfig")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: "let headers = match default_headers {\n  Option::Some(h) => h.copy()\n  Option::None => @runtime.Headers::new()\n}\n{ base_url, auth, default_headers: headers }",
      }),
    ),
  )
  if emits_server_enum {
    file.push(
      @doc.item(
        @doc.DocComment::new([
          "Construct a `ClientConfig` targeting a typed `Server` endpoint.",
        ]),
        @doc.Decl::Fn({
          self_type: Some("ClientConfig"),
          name: "from_server",
          type_params: [],
          params: [
            @doc.FnParam::positional("server", @doc.Name("Server")),
            @doc.FnParam::defaulted("auth", @doc.Name("Auth"), "Auth::None"),
            @doc.FnParam::optional(
              "default_headers",
              @doc.TypeExpr::qualified("runtime", "Headers"),
            ),
          ],
          return_type: Some(@doc.Name("ClientConfig")),
          is_async: false,
          error: @doc.NoRaise,
          vis: @doc.Pub,
          body: "ClientConfig::new(base_url=server.url(), auth~, default_headers?)",
        }),
      ),
    )
  }
  { path: "config.mbt", content: @fmt.render_file(file), }
}

///|
/// Emit a typed `Server` enum (and variable enums for `enum`-constrained
/// server variables) with `Server::url(self) -> String` and `Server::default()`
/// when the spec declares server variables or multiple servers.
fn emit_servers_block(
  servers : Array[@ir.ServerIR],
  type_namer : @name.Namer,
  file : @doc.SourceFile,
) -> Unit {
  let srv_namer = @name.Namer::new()
  let variants : Array[@doc.EnumVariant] = []
  let url_arms : Array[String] = []
  let mut first_default_expr = ""
  let mut any_vars = false
  for idx, s in servers {
    let base_variant = match s.description {
      Some(desc) if !desc.trim().is_empty() && desc.length() <= 32 =>
        @name.ident_pascal(desc)
      _ => if idx == 0 { "Default" } else { "Server\{idx + 1}" }
    }
    let vname = srv_namer.unique_type(base_variant)
    let payload : Array[(String?, @doc.TypeExpr)] = []
    let pat_bindings : Array[String] = []
    let default_args : Array[String] = []
    let var_pairs : Array[String] = []
    let var_namer = @name.Namer::new()
    for v in s.variables {
      any_vars = true
      let pname = var_namer.unique(@name.ident_snake(v.name))
      let name_lit = mbt_string_lit(v.name)
      if !v.enum_.is_empty() {
        let enum_name = type_namer.unique_type(
          "Server\{vname}\{@name.ident_pascal(v.name)}",
        )
        let ev_namer = @name.Namer::new()
        let evs : Array[@doc.EnumVariant] = []
        let wire_arms : Array[String] = []
        let mut def_variant_name = ""
        for raw_val in v.enum_ {
          let ev_name = ev_namer.unique_type(@name.ident_pascal(raw_val))
          evs.push({
            name: ev_name,
            payload: [],
            doc: @doc.DocComment::new(["Wire value: `\{raw_val}`."]),
          })
          wire_arms.push("  \{ev_name} => \{mbt_string_lit(raw_val)}")
          if raw_val == v.default && def_variant_name == "" {
            def_variant_name = ev_name
          }
        }
        if def_variant_name == "" && !evs.is_empty() {
          def_variant_name = evs[0].name
        }
        file.push(
          @doc.enum_item(
            @doc.DocComment::new(
              match v.description {
                Some(d) => [d]
                None => ["Allowed values for server variable `\{v.name}`."]
              },
            ),
            {
              name: enum_name,
              type_params: [],
              vis: @doc.PubAll,
              variants: evs,
              derives: ["Debug", "Eq"],
              non_exhaustive: false,
            },
          ),
        )
        let wire_arms_str = wire_arms.join("\n")
        file.push(
          @doc.item(
            @doc.DocComment::empty(),
            @doc.Decl::Fn({
              self_type: Some(enum_name),
              name: "to_wire",
              type_params: [],
              params: [@doc.FnParam::positional("self", @doc.Name(enum_name))],
              return_type: Some(@doc.Name("String")),
              is_async: false,
              error: @doc.NoRaise,
              vis: @doc.Pub,
              body: "match self {\n\{wire_arms_str}\n}",
            }),
          ),
        )
        payload.push((Some(pname), @doc.Name(enum_name)))
        pat_bindings.push("\{pname}~")
        default_args.push("\{pname}=\{enum_name}::\{def_variant_name}")
        var_pairs.push("(\{name_lit}, \{pname}.to_wire())")
      } else {
        payload.push((Some(pname), @doc.Name("String")))
        pat_bindings.push("\{pname}~")
        default_args.push("\{pname}=\{mbt_string_lit(v.default)}")
        var_pairs.push("(\{name_lit}, \{pname})")
      }
    }
    let doc_lines : Array[String] = ["URL template: `\{s.url}`."]
    match s.description {
      Some(d) => doc_lines.push(d)
      None => ()
    }
    variants.push({
      name: vname,
      payload,
      doc: @doc.DocComment::new(doc_lines),
    })
    let pat = if pat_bindings.is_empty() {
      vname
    } else {
      let joined = pat_bindings.join(", ")
      "\{vname}(\{joined})"
    }
    if idx == 0 {
      first_default_expr = if default_args.is_empty() {
        "Server::\{vname}"
      } else {
        let joined = default_args.join(", ")
        "Server::\{vname}(\{joined})"
      }
    }
    if var_pairs.is_empty() {
      url_arms.push("  \{pat} => \{mbt_string_lit(s.url)}")
    } else {
      let pairs_str = var_pairs.join(", ")
      url_arms.push(
        "  \{pat} => expand_server_template(\{mbt_string_lit(s.url)}, [\{pairs_str}])",
      )
    }
  }
  if any_vars {
    let expand_body =
      #|let vals : Map[String, String] = Map([])
      #|for pair in vars {
      #|  vals[pair.0] = pair.1
      #|}
      #|let out = StringBuilder()
      #|let mut i : Int32 = 0
      #|let mut seg_start : Int32 = 0
      #|let n = template.length()
      #|while i < n {
      #|  if template[i] == '{' {
      #|    let mut j = i + 1
      #|    while j < n && template[j] != '}' && template[j] != '{' {
      #|      j = j + 1
      #|    }
      #|    if j < n && template[j] == '}' {
      #|      let key = template[i + 1:j].to_owned()
      #|      match vals.get(key) {
      #|        Option::Some(v) => {
      #|          if i > seg_start {
      #|            out.write_string(template[seg_start:i].to_owned())
      #|          }
      #|          out.write_string(v)
      #|          i = j + 1
      #|          seg_start = i
      #|          continue
      #|        }
      #|        Option::None => ()
      #|      }
      #|    }
      #|  }
      #|  i = i + 1
      #|}
      #|if seg_start < n {
      #|  out.write_string(template[seg_start:n].to_owned())
      #|}
      #|out.to_string()
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: None,
          name: "expand_server_template",
          type_params: [],
          params: [
            @doc.FnParam::positional("template", @doc.Name("String")),
            @doc.FnParam::positional(
              "vars",
              @doc.Applied(base=@doc.Name("Array"), args=[
                @doc.Tuple([@doc.Name("String"), @doc.Name("String")]),
              ]),
            ),
          ],
          return_type: Some(@doc.Name("String")),
          is_async: false,
          error: @doc.NoRaise,
          vis: @doc.Private,
          body: expand_body,
        }),
      ),
    )
  }
  file.push(
    @doc.enum_item(
      @doc.DocComment::new([
        "Configured OpenAPI server endpoints and variables.",
      ]),
      {
        name: "Server",
        type_params: [],
        vis: @doc.PubAll,
        variants,
        derives: ["Debug", "Eq"],
        non_exhaustive: false,
      },
    ),
  )
  let url_arms_str = url_arms.join("\n")
  file.push(
    @doc.item(
      @doc.DocComment::new([
        "Expand the server URL template with its variable values.",
      ]),
      @doc.Decl::Fn({
        self_type: Some("Server"),
        name: "url",
        type_params: [],
        params: [@doc.FnParam::positional("self", @doc.Name("Server"))],
        return_type: Some(@doc.Name("String")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: "match self {\n\{url_arms_str}\n}",
      }),
    ),
  )
  if first_default_expr != "" {
    file.push(
      @doc.item(
        @doc.DocComment::new([
          "Default server with default variable values from the OpenAPI spec.",
        ]),
        @doc.Decl::Fn({
          self_type: Some("Server"),
          name: "default",
          type_params: [],
          params: [],
          return_type: Some(@doc.Name("Server")),
          is_async: false,
          error: @doc.NoRaise,
          vis: @doc.Pub,
          body: first_default_expr,
        }),
      ),
    )
  }
}

///|
fn GenContext::emit_client_file(
  self : GenContext,
) -> GeneratedFile raise @doc.CodegenError {
  let file = @doc.SourceFile::with_header(self.header_lines())
  let client_name = self.cfg.client_name
  let client_ty = @doc.Applied(base=@doc.Name(client_name), args=[
    @doc.Name("T"),
  ])
  let default_base = self.default_base_url()

  let fields : Array[@doc.StructField] = [
    {
      name: "transport",
      ty: @doc.Name("T"),
      mut_: false,
      vis: @doc.Priv,
      doc: @doc.DocComment::empty(),
      attrs: [],
    },
    {
      name: "config",
      ty: @doc.Name("ClientConfig"),
      mut_: false,
      vis: @doc.Priv,
      doc: @doc.DocComment::empty(),
      attrs: [],
    },
  ]
  if self.client_uses_ws {
    fields.push({
      name: "ws_dialer",
      ty: @doc.TypeExpr::qualified("ws", "WebSocketDialer").object().optional(),
      mut_: false,
      vis: @doc.Priv,
      doc: @doc.DocComment::empty(),
      attrs: [],
    })
  }
  if self.client_uses_stream {
    fields.push({
      name: "stream_transport",
      ty: @doc.TypeExpr::qualified("stream", "StreamingTransport")
      .object()
      .optional(),
      mut_: false,
      vis: @doc.Priv,
      doc: @doc.DocComment::empty(),
      attrs: [],
    })
  }
  file.push(
    @doc.struct_item(
      @doc.DocComment::new([
        "API client parameterized over any `@runtime.Transport` implementation.",
      ]),
      {
        name: client_name,
        type_params: ["T"],
        vis: @doc.Pub,
        fields,
        derives: [],
      },
    ),
  )

  // Client::new
  let new_params : Array[@doc.FnParam] = [
    @doc.FnParam::positional("transport", @doc.Name("T")),
    @doc.FnParam::defaulted(
      "base_url",
      @doc.Name("String"),
      mbt_string_lit(default_base),
    ),
    @doc.FnParam::defaulted("auth", @doc.Name("Auth"), "Auth::None"),
    @doc.FnParam::optional(
      "default_headers",
      @doc.TypeExpr::qualified("runtime", "Headers"),
    ),
  ]
  let ctor_fields : Array[String] = ["transport", "config"]
  if self.client_uses_ws {
    new_params.push(
      @doc.FnParam::optional(
        "ws_dialer",
        @doc.TypeExpr::qualified("ws", "WebSocketDialer").object(),
      ),
    )
    ctor_fields.push("ws_dialer")
  }
  if self.client_uses_stream {
    new_params.push(
      @doc.FnParam::optional(
        "stream_transport",
        @doc.TypeExpr::qualified("stream", "StreamingTransport").object(),
      ),
    )
    ctor_fields.push("stream_transport")
  }
  let ctor_fields_str = ctor_fields.join(", ")
  let new_body = "let config = ClientConfig::new(base_url~, auth~, default_headers?)\n{ \{ctor_fields_str} }"
  file.push(
    @doc.item(
      @doc.DocComment::new(["Create a new client over `transport`."]),
      @doc.Decl::Fn({
        self_type: Some(client_name),
        name: "new",
        type_params: [@doc.TypeParam::plain("T")],
        params: new_params,
        return_type: Some(client_ty),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: new_body,
      }),
    ),
  )

  // Client::new_streaming (convenience constructor when T implements both Transport & StreamingTransport)
  if self.client_uses_stream {
    let ns_params : Array[@doc.FnParam] = [
      @doc.FnParam::positional("transport", @doc.Name("T")),
      @doc.FnParam::defaulted(
        "base_url",
        @doc.Name("String"),
        mbt_string_lit(default_base),
      ),
      @doc.FnParam::defaulted("auth", @doc.Name("Auth"), "Auth::None"),
      @doc.FnParam::optional(
        "default_headers",
        @doc.TypeExpr::qualified("runtime", "Headers"),
      ),
    ]
    let ws_field = if self.client_uses_ws {
      ns_params.push(
        @doc.FnParam::optional(
          "ws_dialer",
          @doc.TypeExpr::qualified("ws", "WebSocketDialer").object(),
        ),
      )
      ", ws_dialer"
    } else {
      ""
    }
    file.push(
      @doc.item(
        @doc.DocComment::new([
          "Create a new client using `transport` for both buffered HTTP and incremental streaming (`@stream.StreamingTransport`).",
        ]),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "new_streaming",
          type_params: [
            @doc.TypeParam::bounded("T", [
              @doc.TypeExpr::qualified("stream", "StreamingTransport"),
            ]),
          ],
          params: ns_params,
          return_type: Some(client_ty),
          is_async: false,
          error: @doc.NoRaise,
          vis: @doc.Pub,
          body: "let config = ClientConfig::new(base_url~, auth~, default_headers?)\n{ transport, config\{ws_field}, stream_transport: Option::Some(transport as &@stream.StreamingTransport) }",
        }),
      ),
    )
  }

  // Client::with_config
  let wc_params : Array[@doc.FnParam] = [
    @doc.FnParam::positional("transport", @doc.Name("T")),
    @doc.FnParam::positional("config", @doc.Name("ClientConfig")),
  ]
  if self.client_uses_ws {
    wc_params.push(
      @doc.FnParam::optional(
        "ws_dialer",
        @doc.TypeExpr::qualified("ws", "WebSocketDialer").object(),
      ),
    )
  }
  if self.client_uses_stream {
    wc_params.push(
      @doc.FnParam::optional(
        "stream_transport",
        @doc.TypeExpr::qualified("stream", "StreamingTransport").object(),
      ),
    )
  }
  let wc_body = "{ \{ctor_fields_str} }"
  file.push(
    @doc.item(
      @doc.DocComment::new([
        "Create a new client from an explicit `ClientConfig`.",
      ]),
      @doc.Decl::Fn({
        self_type: Some(client_name),
        name: "with_config",
        type_params: [@doc.TypeParam::plain("T")],
        params: wc_params,
        return_type: Some(client_ty),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: wc_body,
      }),
    ),
  )

  // Client::config
  file.push(
    @doc.item(
      @doc.DocComment::new(["Inspect the active `ClientConfig`."]),
      @doc.Decl::Fn({
        self_type: Some(client_name),
        name: "config",
        type_params: [@doc.TypeParam::plain("T")],
        params: [@doc.FnParam::positional("self", client_ty)],
        return_type: Some(@doc.Name("ClientConfig")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: "self.config",
      }),
    ),
  )

  // Client::with_auth
  let mut copy_fields = "transport: self.transport, config: new_config"
  if self.client_uses_ws {
    copy_fields = copy_fields + ", ws_dialer: self.ws_dialer"
  }
  if self.client_uses_stream {
    copy_fields = copy_fields + ", stream_transport: self.stream_transport"
  }
  file.push(
    @doc.item(
      @doc.DocComment::new([
        "Return a copy of this client with updated authentication credentials.",
      ]),
      @doc.Decl::Fn({
        self_type: Some(client_name),
        name: "with_auth",
        type_params: [@doc.TypeParam::plain("T")],
        params: [
          @doc.FnParam::positional("self", client_ty),
          @doc.FnParam::positional("auth", @doc.Name("Auth")),
        ],
        return_type: Some(client_ty),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: "let new_config : ClientConfig = { base_url: self.config.base_url, auth, default_headers: self.config.default_headers.copy() }\n{ \{copy_fields} }",
      }),
    ),
  )

  // Client::with_base_url
  file.push(
    @doc.item(
      @doc.DocComment::new([
        "Return a copy of this client targeting a different `base_url`.",
      ]),
      @doc.Decl::Fn({
        self_type: Some(client_name),
        name: "with_base_url",
        type_params: [@doc.TypeParam::plain("T")],
        params: [
          @doc.FnParam::positional("self", client_ty),
          @doc.FnParam::positional("base_url", @doc.Name("String")),
        ],
        return_type: Some(client_ty),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Pub,
        body: "let new_config : ClientConfig = { base_url, auth: self.config.auth, default_headers: self.config.default_headers.copy() }\n{ \{copy_fields} }",
      }),
    ),
  )

  if self.operations.is_empty() {
    return { path: "client.mbt", content: @fmt.render_file(file), }
  }

  // Internal helper: join Cookie headers per RFC 6265 §5.4 and skip empty strings
  let cookie_body =
    #|if cookie.is_empty() {
    #|  return
    #|}
    #|match headers.get("Cookie") {
    #|  Option::Some(existing) if !existing.is_empty() =>
    #|    headers.set("Cookie", existing + "; " + cookie)
    #|  _ => headers.set("Cookie", cookie)
    #|}
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Fn({
        self_type: None,
        name: "append_cookie",
        type_params: [],
        params: [
          @doc.FnParam::positional(
            "headers",
            @doc.TypeExpr::qualified("runtime", "Headers"),
          ),
          @doc.FnParam::positional("cookie", @doc.Name("String")),
        ],
        return_type: Some(@doc.Name("Unit")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Private,
        body: cookie_body,
      }),
    ),
  )

  // Recursive auth application helpers supporting single and `Auth::Combined`.
  let auth_query_body =
    #|match auth {
    #|  Auth::ApiKeyQuery(name~, value~) => {
    #|    let pair = @encoding.percent_encode(name) + "=" + @encoding.percent_encode(value)
    #|    if query == "" { pair } else { query + "&" + pair }
    #|  }
    #|  Auth::Combined(items) => {
    #|    let mut acc = query
    #|    for item in items {
    #|      acc = apply_auth_query(item, acc)
    #|    }
    #|    acc
    #|  }
    #|  _ => query
    #|}
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Fn({
        self_type: None,
        name: "apply_auth_query",
        type_params: [],
        params: [
          @doc.FnParam::positional("auth", @doc.Name("Auth")),
          @doc.FnParam::positional("query", @doc.Name("String")),
        ],
        return_type: Some(@doc.Name("String")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Private,
        body: auth_query_body,
      }),
    ),
  )
  let auth_headers_body =
    #|match auth {
    #|  Auth::None | Auth::ApiKeyQuery(..) => ()
    #|  Auth::Bearer(token) => headers.set("Authorization", "Bearer " + token)
    #|  Auth::Basic(username~, password~) => {
    #|    let encoded = @rjson.base64_encode(@runtime.utf8_encode(username + ":" + password))
    #|    headers.set("Authorization", "Basic " + encoded)
    #|  }
    #|  Auth::ApiKeyHeader(name~, value~) => headers.set(name, value)
    #|  Auth::ApiKeyCookie(name~, value~) =>
    #|    append_cookie(headers, @encoding.format_cookie_scalar(name, value))
    #|  Auth::Combined(items) =>
    #|    for item in items {
    #|      apply_auth_headers(item, headers)
    #|    }
    #|}
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Fn({
        self_type: None,
        name: "apply_auth_headers",
        type_params: [],
        params: [
          @doc.FnParam::positional("auth", @doc.Name("Auth")),
          @doc.FnParam::positional(
            "headers",
            @doc.TypeExpr::qualified("runtime", "Headers"),
          ),
        ],
        return_type: Some(@doc.Name("Unit")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Private,
        body: auth_headers_body,
      }),
    ),
  )

  // Internal helper: apply default headers and authentication credentials
  let any_op_servers = self.operations.iter().any(op => !op.servers.is_empty())
  let default_base_lit = mbt_string_lit(default_base)
  let base_expr = if any_op_servers {
    "let effective_base = if base_url_override != \"\" && (self.config.base_url == \"\" || self.config.base_url == \{default_base_lit}) { base_url_override } else { self.config.base_url }\nlet url = @encoding.join_url(effective_base, path, query=full_query)"
  } else {
    "let url = @encoding.join_url(self.config.base_url, path, query=full_query)"
  }
  let prepare_body = "let full_query = if apply_auth {\n  apply_auth_query(self.config.auth, query)\n} else {\n  query\n}\n" +
    base_expr +
    "\nlet req = @runtime.Request::new(http_method~, url~)\n" +
    "for entry in self.config.default_headers.entries() {\n" +
    "  if entry.0.to_lower() == \"cookie\" {\n" +
    "    append_cookie(req.headers(), entry.1)\n" +
    "  } else {\n" +
    "    req.headers().append(entry.0, entry.1)\n" +
    "  }\n" +
    "}\n" +
    "if apply_auth {\n" +
    "  apply_auth_headers(self.config.auth, req.headers())\n" +
    "}\n" +
    "req"
  let prepare_params : Array[@doc.FnParam] = [
    @doc.FnParam::positional("self", client_ty),
    @doc.FnParam::labelled("http_method", @doc.Name("String")),
    @doc.FnParam::labelled("path", @doc.Name("String")),
    @doc.FnParam::defaulted("query", @doc.Name("String"), "\"\""),
    @doc.FnParam::defaulted("apply_auth", @doc.Name("Bool"), "true"),
  ]
  if any_op_servers {
    prepare_params.push(
      @doc.FnParam::defaulted("base_url_override", @doc.Name("String"), "\"\""),
    )
  }
  file.push(
    @doc.item(
      @doc.DocComment::empty(),
      @doc.Decl::Fn({
        self_type: Some(client_name),
        name: "prepare_request",
        type_params: [@doc.TypeParam::plain("T")],
        params: prepare_params,
        return_type: Some(@doc.TypeExpr::qualified("runtime", "Request")),
        is_async: false,
        error: @doc.NoRaise,
        vis: @doc.Private,
        body: prepare_body,
      }),
    ),
  )

  let err_name = self.cfg.error_name
  if self.client_uses_path_params {
    let expand_path_body = "ignore(self)\ntry @encoding.expand_path(template, params, pre_encoded~) catch {\n  @encoding.MissingPathParam(n) => {\n    let __err = \{err_name}::InvalidParam(name=n, message=\"missing path parameter\")\n    raise __err\n  }\n  @encoding.InvalidValue(msg) => {\n    let __err = \{err_name}::InvalidParam(name=\"path\", message=msg)\n    raise __err\n  }\n}"
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "expand_op_path",
          type_params: [@doc.TypeParam::plain("T")],
          params: [
            @doc.FnParam::positional("self", client_ty),
            @doc.FnParam::positional("template", @doc.Name("String")),
            @doc.FnParam::positional(
              "params",
              @doc.Applied(base=@doc.Name("Array"), args=[
                @doc.Tuple([@doc.Name("String"), @doc.Name("String")]),
              ]),
            ),
            @doc.FnParam::defaulted(
              "pre_encoded",
              @doc.Applied(base=@doc.Name("Array"), args=[
                @doc.Tuple([@doc.Name("String"), @doc.Name("String")]),
              ]),
              "[]",
            ),
          ],
          return_type: Some(@doc.Name("String")),
          is_async: false,
          error: @doc.TypedRaise(@doc.Name(err_name)),
          vis: @doc.Private,
          body: expand_path_body,
        }),
      ),
    )
  }

  if self.client_uses_send_request {
    let send_body = "try self.transport.send(req) catch {\n  e => {\n    let __err = \{err_name}::Transport(e)\n    raise __err\n  }\n}"
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "send_request",
          type_params: [
            @doc.TypeParam::bounded("T", [
              @doc.TypeExpr::qualified("runtime", "Transport"),
            ]),
          ],
          params: [
            @doc.FnParam::positional("self", client_ty),
            @doc.FnParam::positional(
              "req",
              @doc.TypeExpr::qualified("runtime", "Request"),
            ),
          ],
          return_type: Some(@doc.TypeExpr::qualified("runtime", "Response")),
          is_async: true,
          error: @doc.TypedRaise(@doc.Name(err_name)),
          vis: @doc.Private,
          body: send_body,
        }),
      ),
    )
  }

  if self.client_uses_api_error {
    let api_err_body = "ignore(self)\nlet body = resp.text()\nlet parsed : @cjson.Json? = try Option::Some(@rjson.parse_json(body)) catch {\n  _ => Option::None\n}\n\{err_name}::Api(status=resp.status(), body~, parsed~)"
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "api_error_from_response",
          type_params: [@doc.TypeParam::plain("T")],
          params: [
            @doc.FnParam::positional("self", client_ty),
            @doc.FnParam::positional(
              "resp",
              @doc.TypeExpr::qualified("runtime", "Response"),
            ),
          ],
          return_type: Some(@doc.Name(err_name)),
          is_async: false,
          error: @doc.NoRaise,
          vis: @doc.Private,
          body: api_err_body,
        }),
      ),
    )
  }

  if self.client_uses_decode_json {
    let decode_body = "ignore(self)\nlet body = resp.text()\nlet json = try @rjson.parse_json(body) catch {\n  e => {\n    let __err = \{err_name}::Decode(status=resp.status(), message=e.to_string(), body~)\n    raise __err\n  }\n}\nlet reader = @rjson.JsonReader::root(json)\ntry decode(reader) catch {\n  e => {\n    let __err = \{err_name}::Decode(status=resp.status(), message=e.to_string(), body~)\n    raise __err\n  }\n}"
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "decode_json_response",
          type_params: [@doc.TypeParam::plain("T"), @doc.TypeParam::plain("R")],
          params: [
            @doc.FnParam::positional("self", client_ty),
            @doc.FnParam::positional(
              "resp",
              @doc.TypeExpr::qualified("runtime", "Response"),
            ),
            @doc.FnParam::positional(
              "decode",
              @doc.Arrow(
                args=[@doc.TypeExpr::qualified("rjson", "JsonReader")],
                ret=@doc.Name("R"),
                error=@doc.TypedRaise(
                  @doc.TypeExpr::qualified("cjson", "JsonDecodeError"),
                ),
                is_async=false,
              ),
            ),
          ],
          return_type: Some(@doc.Name("R")),
          is_async: false,
          error: @doc.TypedRaise(@doc.Name(err_name)),
          vis: @doc.Private,
          body: decode_body,
        }),
      ),
    )
  }

  if self.client_uses_stream {
    let send_stream_body = "match self.stream_transport {\n  Option::Some(__st) =>\n    try __st.send_stream(req) catch {\n      e => {\n        let __err = \{err_name}::Transport(e)\n        raise __err\n      }\n    }\n  Option::None =>\n    try @stream.BufferedStreamingTransport::new(self.transport).send_stream(req) catch {\n      e => {\n        let __err = \{err_name}::Transport(e)\n        raise __err\n      }\n    }\n}"
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "send_stream_request",
          type_params: [
            @doc.TypeParam::bounded("T", [
              @doc.TypeExpr::qualified("runtime", "Transport"),
            ]),
          ],
          params: [
            @doc.FnParam::positional("self", client_ty),
            @doc.FnParam::positional(
              "req",
              @doc.TypeExpr::qualified("runtime", "Request"),
            ),
          ],
          return_type: Some(
            @doc.TypeExpr::qualified("stream", "StreamingResponse"),
          ),
          is_async: true,
          error: @doc.TypedRaise(@doc.Name(err_name)),
          vis: @doc.Private,
          body: send_stream_body,
        }),
      ),
    )
    let stream_err_body = "ignore(self)\nlet raw = try sresp.read_all() catch {\n  _ => b\"\"\n}\nlet body = @runtime.utf8_decode(raw)\nlet parsed : @cjson.Json? = try Option::Some(@rjson.parse_json(body)) catch {\n  _ => Option::None\n}\n\{err_name}::Api(status=sresp.status(), body~, parsed~)"
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: Some(client_name),
          name: "api_error_from_stream_response",
          type_params: [@doc.TypeParam::plain("T")],
          params: [
            @doc.FnParam::positional("self", client_ty),
            @doc.FnParam::positional(
              "sresp",
              @doc.TypeExpr::qualified("stream", "StreamingResponse"),
            ),
          ],
          return_type: Some(@doc.Name(err_name)),
          is_async: true,
          error: @doc.ExplicitNoraise,
          vis: @doc.Private,
          body: stream_err_body,
        }),
      ),
    )
  }

  if self.client_uses_ws {
    let ws_body =
      #|let lower = url.to_lower()
      #|if lower.has_prefix("https://") {
      #|  "wss://" + url[8:].to_owned()
      #|} else if lower.has_prefix("http://") {
      #|  "ws://" + url[7:].to_owned()
      #|} else {
      #|  url
      #|}
    file.push(
      @doc.item(
        @doc.DocComment::empty(),
        @doc.Decl::Fn({
          self_type: None,
          name: "http_url_to_ws",
          type_params: [],
          params: [@doc.FnParam::positional("url", @doc.Name("String"))],
          return_type: Some(@doc.Name("String")),
          is_async: false,
          error: @doc.NoRaise,
          vis: @doc.Private,
          body: ws_body,
        }),
      ),
    )
  }

  { path: "client.mbt", content: @fmt.render_file(file), }
}
