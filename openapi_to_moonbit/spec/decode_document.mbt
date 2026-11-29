// Top-level OpenAPI 3.0 Document and SecurityScheme decoding.

///|
/// Decode the whole document. Returns `None` on fatal shape errors (the
/// root, `openapi`, or `info` missing/malformed) — diagnostics carry details.
pub fn decode_document(root : Node, diags : Diagnostics) -> OpenApiDoc? {
  let root_obj = match expect_object(root, "", "OpenAPI document", diags) {
    Some(value) => value
    None => return None
  }
  let openapi = match req_str(root_obj, "openapi", "", "document", diags) {
    Some(v) => v
    None => return None
  }
  if !openapi.has_prefix("3.") {
    diags.unsupported(
      "W-version",
      "/openapi",
      "only OpenAPI 3.x documents are supported, got \"\{openapi}\"",
    )
  }
  let is_oas_31 = openapi.has_prefix("3.1")
  diags.set_oas_31(is_oas_31)
  let json_schema_dialect = opt_str(root_obj, "jsonSchemaDialect", "", diags)
  let info : Info = match root_obj.get("info") {
    Some(Object(info_obj)) => {
      let title = req_str(info_obj, "title", "/info", "info", diags)
      let version = req_str(info_obj, "version", "/info", "info", diags)
      let description = opt_str(info_obj, "description", "/info", diags)
      match (title, version) {
        (Some(title), Some(version)) =>
          {
            title,
            version,
            description,
            extras: collect_extras(info_obj, ["title", "version", "description"]),
          }
        _ => return None
      }
    }
    Some(_) => {
      diags.error("E-type", "/info", "info must be an object")
      return None
    }
    None => {
      diags.error("E-missing", "/info", "document requires \"info\"")
      return None
    }
  }
  let servers = decode_servers(root_obj, "", diags)
  let path_extras : Array[(String, Node)] = []
  let webhooks : Array[(String, PathItem)] = match root_obj.get("webhooks") {
    Some(Object(webhooks_obj)) => {
      let out : Array[(String, PathItem)] = []
      for entry in webhooks_obj.entries {
        let (name, wh_node) = entry
        if name.has_prefix("x-") {
          path_extras.push(("webhooks/" + name, wh_node))
          continue
        }
        let wh_pointer = pointer_join("/webhooks", name)
        match decode_path_item(wh_node, wh_pointer, diags) {
          Some(item) => out.push((name, item))
          None => ()
        }
      }
      out
    }
    Some(_) => {
      diags.error("E-type", "/webhooks", "webhooks must be an object")
      []
    }
    None => []
  }
  let has_oas31_alt_root = is_oas_31 &&
    (root_obj.contains("webhooks") || root_obj.contains("components"))
  let paths : Array[(String, PathItem)] = match root_obj.get("paths") {
    None => {
      if !has_oas31_alt_root {
        diags.error("E-missing", "/paths", "document requires \"paths\"")
      }
      []
    }
    Some(Object(paths_obj)) => {
      let out : Array[(String, PathItem)] = []
      for entry in paths_obj.entries {
        let (path, path_node) = entry
        if path.has_prefix("x-") {
          path_extras.push(("paths/" + path, path_node))
          continue
        }
        let path_pointer = pointer_join("/paths", path)
        match decode_path_item(path_node, path_pointer, diags) {
          Some(item) => out.push((path, item))
          None => ()
        }
      }
      out
    }
    Some(_) => {
      diags.error("E-type", "/paths", "paths must be an object")
      []
    }
  }
  let components : Components? = match root_obj.get("components") {
    Some(Object(components_obj)) => {
      let schemas : Array[(String, RefOr[Schema])] = []
      match components_obj.get("schemas") {
        Some(Object(schemas_obj)) =>
          for entry in schemas_obj.entries {
            let (name, schema_node) = entry
            let schema_pointer = pointer_join("/components/schemas", name)
            match decode_schema(schema_node, schema_pointer, diags) {
              Some(decoded) => schemas.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/schemas", "schemas must be an object",
          )
        None => ()
      }
      let security_schemes : Array[(String, RefOr[SecurityScheme])] = []
      match components_obj.get("securitySchemes") {
        Some(Object(schemes_obj)) =>
          for entry in schemes_obj.entries {
            let (name, scheme_node) = entry
            let scheme_pointer = pointer_join(
              "/components/securitySchemes", name,
            )
            match decode_security_scheme(scheme_node, scheme_pointer, diags) {
              Some(decoded) => security_schemes.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/securitySchemes", "securitySchemes must be an object",
          )
        None => ()
      }
      let parameters : Array[(String, RefOr[Parameter])] = []
      match components_obj.get("parameters") {
        Some(Object(params_obj)) =>
          for entry in params_obj.entries {
            let (name, param_node) = entry
            let ptr = pointer_join("/components/parameters", name)
            match decode_parameter(param_node, ptr, diags) {
              Some(decoded) => parameters.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/parameters", "parameters must be an object",
          )
        None => ()
      }
      let request_bodies : Array[(String, RefOr[RequestBody])] = []
      match components_obj.get("requestBodies") {
        Some(Object(bodies_obj)) =>
          for entry in bodies_obj.entries {
            let (name, body_node) = entry
            let ptr = pointer_join("/components/requestBodies", name)
            match decode_request_body(body_node, ptr, diags) {
              Some(decoded) => request_bodies.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/requestBodies", "requestBodies must be an object",
          )
        None => ()
      }
      let responses : Array[(String, RefOr[Response])] = []
      match components_obj.get("responses") {
        Some(Object(resps_obj)) =>
          for entry in resps_obj.entries {
            let (name, resp_node) = entry
            let ptr = pointer_join("/components/responses", name)
            match decode_response(resp_node, ptr, diags) {
              Some(decoded) => responses.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/responses", "responses must be an object",
          )
        None => ()
      }
      let headers : Array[(String, RefOr[Header])] = []
      match components_obj.get("headers") {
        Some(Object(hdrs_obj)) =>
          for entry in hdrs_obj.entries {
            let (name, hdr_node) = entry
            let ptr = pointer_join("/components/headers", name)
            match decode_header(hdr_node, ptr, diags) {
              Some(decoded) => headers.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/headers", "headers must be an object",
          )
        None => ()
      }
      let path_items : Array[(String, RefOr[PathItem])] = []
      match components_obj.get("pathItems") {
        Some(Object(items_obj)) =>
          for entry in items_obj.entries {
            let (name, pi_node) = entry
            let ptr = pointer_join("/components/pathItems", name)
            match decode_path_item_ref(pi_node, ptr, diags) {
              Some(decoded) => path_items.push((name, decoded))
              None => ()
            }
          }
        Some(_) =>
          diags.error(
            "E-type", "/components/pathItems", "pathItems must be an object",
          )
        None => ()
      }
      let other : Array[(String, Node)] = []
      for entry in components_obj.entries {
        let (key, value) = entry
        if !(key
          is ("schemas"
          | "securitySchemes"
          | "parameters"
          | "requestBodies"
          | "responses"
          | "headers"
          | "pathItems")) {
          other.push((key, value))
        }
      }
      Some({
        schemas,
        security_schemes,
        parameters,
        request_bodies,
        responses,
        headers,
        path_items,
        other_sections: other,
      })
    }
    Some(_) => {
      diags.error("E-type", "/components", "components must be an object")
      None
    }
    None => None
  }
  let security : Array[SecurityAlternative] = match root_obj.get("security") {
    Some(security_node) =>
      decode_security_requirements(security_node, "/security", diags)
    None => []
  }
  let tags : Array[Tag] = match root_obj.get("tags") {
    Some(Array(tag_nodes)) => {
      let out : Array[Tag] = []
      for i, tag_node in tag_nodes {
        let tag_pointer = "/tags/" + i.to_string()
        match tag_node {
          Object(tag_obj) =>
            match req_str(tag_obj, "name", tag_pointer, "tag", diags) {
              Some(name) =>
                out.push({
                  name,
                  description: opt_str(
                    tag_obj, "description", tag_pointer, diags,
                  ),
                  extras: collect_extras(tag_obj, ["name", "description"]),
                })
              None => ()
            }
          _ => diags.error("E-type", tag_pointer, "tag must be an object")
        }
      }
      out
    }
    Some(_) => {
      diags.error("E-type", "/tags", "tags must be an array")
      []
    }
    None => []
  }
  let extras = collect_extras(root_obj, [
    "openapi", "jsonSchemaDialect", "info", "servers", "paths", "webhooks", "components",
    "security", "tags",
  ])
  for pe in path_extras {
    extras.push(pe)
  }
  Some({
    openapi,
    json_schema_dialect,
    info,
    servers,
    paths,
    webhooks,
    components,
    security,
    tags,
    extras,
  })
}

///|
pub fn decode_security_scheme(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> RefOr[SecurityScheme]? {
  decode_ref_or(node, pointer, diags, decode_security_scheme_item)
}

///|
fn decode_oauth_flow(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> OAuthFlow? {
  let obj = match expect_object(node, pointer, "OAuth flow", diags) {
    Some(v) => v
    None => return None
  }
  let scopes : Array[(String, String)] = []
  let scopes_ptr = pointer_join(pointer, "scopes")
  match obj.get("scopes") {
    Some(Object(sc_obj)) =>
      for entry in sc_obj.entries {
        match entry.1 {
          Str(desc) => scopes.push((entry.0, desc))
          _ =>
            diags.error(
              "E-type",
              pointer_join(scopes_ptr, entry.0),
              "OAuth scope description must be a string",
            )
        }
      }
    Some(_) => diags.error("E-type", scopes_ptr, "scopes must be an object")
    None => ()
  }
  Some({
    authorization_url: opt_str(obj, "authorizationUrl", pointer, diags),
    token_url: opt_str(obj, "tokenUrl", pointer, diags),
    refresh_url: opt_str(obj, "refreshUrl", pointer, diags),
    scopes,
  })
}

///|
fn decode_oauth_flows(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> OAuthFlows {
  let flows_ptr = pointer_join(pointer, "flows")
  match obj.get("flows") {
    Some(Object(f_obj)) => {
      let decode_opt = (k : String) => {
        match f_obj.get(k) {
          Some(n) => decode_oauth_flow(n, pointer_join(flows_ptr, k), diags)
          None => None
        }
      }
      {
        implicit: decode_opt("implicit"),
        password: decode_opt("password"),
        client_credentials: decode_opt("clientCredentials"),
        authorization_code: decode_opt("authorizationCode"),
      }
    }
    Some(_) => {
      diags.error("E-type", flows_ptr, "flows must be an object")
      {
        implicit: None,
        password: None,
        client_credentials: None,
        authorization_code: None,
      }
    }
    None =>
      {
        implicit: None,
        password: None,
        client_credentials: None,
        authorization_code: None,
      }
  }
}

///|
fn decode_security_scheme_type(
  obj : ObjectNode,
  pointer : String,
  diags : Diagnostics,
) -> SecuritySchemeType? {
  match obj.get("type") {
    Some(Str("http")) =>
      match req_str(obj, "scheme", pointer, "http security scheme", diags) {
        Some(scheme) =>
          Some(
            Http(
              scheme~,
              bearer_format=opt_str(obj, "bearerFormat", pointer, diags),
            ),
          )
        None => None
      }
    Some(Str("apiKey")) => {
      let location : ParameterLocation? = match obj.get("in") {
        Some(Str("query")) => Some(Query)
        Some(Str("header")) => Some(Header)
        Some(Str("cookie")) => Some(Cookie)
        Some(Str(bad)) => {
          diags.error(
            "E-value",
            pointer_join(pointer, "in"),
            "apiKey security scheme \"in\" must be query, header, or cookie; got \"\{bad}\"",
          )
          None
        }
        Some(_) => {
          diags.error(
            "E-type",
            pointer_join(pointer, "in"),
            "in must be a string",
          )
          None
        }
        None => {
          diags.error(
            "E-missing",
            pointer_join(pointer, "in"),
            "apiKey security scheme requires \"in\"",
          )
          None
        }
      }
      let name = req_str(obj, "name", pointer, "apiKey security scheme", diags)
      match (location, name) {
        (Some(loc), Some(name)) => Some(ApiKey(location=loc, name~))
        _ => None
      }
    }
    Some(Str("oauth2")) =>
      Some(Oauth2(flows=decode_oauth_flows(obj, pointer, diags)))
    Some(Str("openIdConnect")) => {
      let url = opt_str(obj, "openIdConnectUrl", pointer, diags).unwrap_or("")
      Some(OpenIdConnect(url~))
    }
    Some(Str(other)) => {
      diags.unsupported(
        "W-scheme-type",
        pointer_join(pointer, "type"),
        "security scheme type \"\{other}\" is not modeled; preserved in extras",
      )
      Some(Other(other))
    }
    Some(_) => {
      diags.error(
        "E-type",
        pointer_join(pointer, "type"),
        "type must be a string",
      )
      None
    }
    None => {
      diags.error(
        "E-missing",
        pointer_join(pointer, "type"),
        "security scheme requires \"type\"",
      )
      None
    }
  }
}

///|
fn decode_security_scheme_item(
  node : Node,
  pointer : String,
  diags : Diagnostics,
) -> SecurityScheme? {
  let obj = match expect_object(node, pointer, "security scheme", diags) {
    Some(value) => value
    None => return None
  }
  let type_ = match decode_security_scheme_type(obj, pointer, diags) {
    Some(t) => t
    None => return None
  }
  Some({
    type_,
    description: opt_str(obj, "description", pointer, diags),
    // NOTE: flows / openIdConnectUrl / unknown-scheme properties are kept in
    // extras so nothing is silently dropped.
    extras: collect_extras(obj, [
      "type", "description", "scheme", "bearerFormat", "in", "name", "flows", "openIdConnectUrl",
    ]),
  })
}
